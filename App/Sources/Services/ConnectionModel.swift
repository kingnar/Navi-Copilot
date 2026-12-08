import Foundation
import Observation
import NaviCore

struct RawLine: Identifiable, Equatable {
    let id: Int
    let text: String
    let valid: Bool
}

enum LinkState: Equatable {
    case idle, connecting, connected, silent(Int), disconnected(String), localNetworkDenied
}

/// 数据源连接与监视的 UI 模型。数据全部在主线程上整理，对界面只暴露 2 Hz 节流后的快照。
@MainActor
@Observable
final class ConnectionModel {
    var host = "192.168.1.1"
    var port = "8888"
    var link: LinkState = .idle
    var rawLines: [RawLine] = []
    var okCount = 0
    var badCount = 0
    var snapshot = OwnShipSnapshot()
    var recording = false
    var recordingPath: String?
    var demoRunning = false
    var useUDP = false
    var replayFiles: [URL] = []
    var replaying = false
    var replayProgress = ""
    /// 2 Hz 节流后的目标评估（列表用）；地图用 `mapFrame()` 自取最新值。
    var rows: [TargetRow] = []
    var berthMode = false
    /// 泊位线来源（由界面注入）：用于系泊抑制中「距任一泊位线 < 50 m」的判据（审 P10）
    var berthLines: () -> [BerthLine] = { [] }
    /// 对水航速（VHW，10 s 内有效），nil = 无。
    var stwKnots: Double?
    @ObservationIgnored private var stwLast: (v: Double, t: Double)?
    // 引航终端：健康面板、源间校验、ROT 零偏、本船识别（2 Hz 节流写入）
    var healthRows: [SourceHealth.Row] = []
    var checksumAlarm = false
    var checksumCounts: (bad: Int, total: Int) = (0, 0)
    var proprietaryHints: [String] = []
    var crossIssues: [OwnShipFusion.CrossCheckIssue] = []
    var rotBias: RotBiasCheck.Result = .collecting(["无数据"])
    var ownCandidate: AISTarget?
    var ownMMSINote: String?
    /// 本次连接收到的本船 AIS 静态信息（VDO 类型 5 / 24）；nil = 尚未收到。
    var ownStaticInfo: OwnStatic?
    /// 预测校核（SPEC §4.2）：2 Hz 节流更新；样本不足为 nil（界面显示「采集中」）。
    var predictionSummary: PredictionCheck.Summary?
    @ObservationIgnored private var predCheck = PredictionCheck(horizon: 30)
    /// 预测校核时长（秒）；变更时重新采集。
    func setCheckHorizon(_ h: Double) {
        guard h != predCheck.horizon else { return }
        predCheck = PredictionCheck(horizon: h); predictionSummary = nil
    }
    /// 每 0.5 s 与快照一起调用（航线导航等外部模块挂接）。
    @ObservationIgnored var onTick: ((OwnShipSnapshot) -> Void)?
    private var health = SourceHealth()
    private var rotCheck = RotBiasCheck()
    private var replayTask: Task<Void, Never>?

    private let maxRaw = 300
    private var nextID = 0
    private var framer = LineFramer()
    private var assembler = AISAssembler()
    private var fusion = OwnShipFusion()
    private var store = AISTargetStore()
    private var streamTask: Task<Void, Never>?
    private var uiTask: Task<Void, Never>?
    private var demoServer: EmitterServer?
    private var recordHandle: FileHandle?
    private let clockStart = ContinuousClock.now
    private var sourceName = "plug"

    private var now: Double { clockStart.duration(to: .now).inSeconds }

    func applyPreset(_ p: DevicePreset) {
        host = p.host ?? host
        port = String(p.port)
        sourceName = p.name
        useUDP = (p.transport == .udp)
    }

    func connect() {
        guard let p = UInt16(port), !host.isEmpty else { link = .disconnected("地址或端口无效"); return }
        if useUDP {
            sourceName = "UDP \(p)"
            start(UDPSource.events(.init(port: p)))
        } else {
            start(TCPSource.events(TCPSourceConfig(host: host, port: p)))
        }
    }

    func startDemo(targets: Int = 0) {
        Task {
            do {
                let server = try EmitterServer(scenario: .berthing, timeScale: 1, targetCount: targets)
                try await server.start()
                demoServer = server
                demoRunning = true
                sourceName = "演示船"
                start(TCPSource.events(TCPSourceConfig(host: "127.0.0.1", port: server.port)))
            } catch { link = .disconnected("演示船启动失败：\(error.localizedDescription)") }
        }
    }

    /// 进入后台宽限期结束：断线并记住「回前台要重连」；读数继续按时龄变过期（uiTask 不停）。
    private(set) var suspendedForBackground = false
    var isLive: Bool { switch link { case .connecting, .connected, .silent: return true; default: return false } }
    func suspendForBackground() {
        guard isLive, !replaying, !demoRunning else { return }
        suspendedForBackground = true
        gapClearTask?.cancel()
        backgroundGap = .reconnecting
        disconnect()
        link = .disconnected("已在后台断开，回到前台将自动重连")
    }
    /// 后台断线 / 重连提示：断开期间与重连后收到新数据前一直显示，恢复后再停留数秒，避免引航员把空读数当成「没有数据」。
    enum BackgroundGap: Equatable { case reconnecting, restored }
    private(set) var backgroundGap: BackgroundGap?
    private var gapBaselineOK = 0
    private var gapClearTask: Task<Void, Never>?
    func resumeFromBackground() {
        guard suspendedForBackground else { return }
        suspendedForBackground = false
        gapClearTask?.cancel()
        backgroundGap = .reconnecting
        gapBaselineOK = okCount
        connect()
    }
    /// 每次收到有效语句后调用：重连后首次有新数据即转为「已恢复」，6 秒后自动消失。
    private func noteDataArrived() {
        guard backgroundGap == .reconnecting, okCount > gapBaselineOK else { return }
        backgroundGap = .restored
        gapClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.backgroundGap = nil }
        }
    }

    func disconnect() {
        if !suspendedForBackground { backgroundGap = nil }
        streamTask?.cancel(); streamTask = nil
        // uiTask 保持运行：断开后读数的时龄继续增长并标「过期」，不能冻结成看似新鲜的数字。
        replayTask?.cancel(); replayTask = nil; replaying = false; replayProgress = ""
        demoServer?.stop(); demoServer = nil; demoRunning = false
        stopRecording()
        link = .idle
    }

    func clear() { rawLines.removeAll(); okCount = 0; badCount = 0 }

    // MARK: 记录

    func startRecording() {
        let dir = URL.applicationSupportDirectory.appending(path: "NaviCopilot/recordings", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "")
        let url = dir.appending(path: "\(stamp).nmealog")
        FileManager.default.createFile(atPath: url.path, contents: Data("# NaviCopilot 记录：单调秒\\tUTC\\t来源\\t原始语句\n".utf8))
        recordHandle = try? FileHandle(forWritingTo: url)
        _ = try? recordHandle?.seekToEnd()
        recording = recordHandle != nil
        recordingPath = recording ? url.lastPathComponent : nil
    }

    func stopRecording() {
        try? recordHandle?.close(); recordHandle = nil; recording = false
    }

    // MARK: 内部

    private func resetPipeline() {
        framer = LineFramer(); assembler = AISAssembler(); fusion = OwnShipFusion(); store = AISTargetStore(); rows = []
        health = SourceHealth(); rotCheck = RotBiasCheck(); predCheck = PredictionCheck(horizon: predCheck.horizon); predictionSummary = nil; ownCandidate = nil; ownMMSINote = nil; ownStaticInfo = nil
        uiTask?.cancel()
        uiTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                self.snapshot = self.fusion.snapshot(at: self.now)
                self.stwKnots = self.stwLast.flatMap { self.now - $0.t < 10 ? $0.v : nil }
                self.rows = self.mapFrame().rows
                self.updatePredictionCheck()
                self.refreshTerminal()
                self.onTick?(self.snapshot)
            }
        }
    }

    // MARK: 回放

    func refreshReplayFiles() {
        let dir = URL.applicationSupportDirectory.appending(path: "NaviCopilot/recordings", directoryHint: .isDirectory)
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        replayFiles = urls.filter { $0.pathExtension == "nmealog" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func startReplay(_ url: URL, speed: Double) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { link = .disconnected("读不到记录文件"); return }
        let parsed = Recording.parse(text)
        guard !parsed.lines.isEmpty else { link = .disconnected("记录文件为空或格式不对（跳过 \(parsed.skipped) 行）"); return }
        streamTask?.cancel(); replayTask?.cancel()
        resetPipeline(); clear()
        link = .connected; replaying = true
        let schedule = ReplaySchedule(lines: parsed.lines, speed: speed)
        let total = schedule.items.count
        replayTask = Task { [weak self] in
            var last = 0.0
            for (i, item) in schedule.items.enumerated() {
                try? await Task.sleep(for: .seconds(max(0, item.at - last)))
                last = item.at
                guard let self, !Task.isCancelled else { return }
                self.sourceName = item.line.source
                self.handle(.data(Array((item.line.raw + "\r\n").utf8)))
                self.replayProgress = "\(i + 1)/\(total)"
            }
            self?.replaying = false
            self?.link = .idle
        }
    }

    private func start(_ events: AsyncStream<TransportEvent>) {
        streamTask?.cancel(); replayTask?.cancel(); replaying = false
        resetPipeline()
        streamTask = Task { [weak self] in
            for await ev in events {
                guard let self, !Task.isCancelled else { return }
                self.handle(ev)
            }
        }
    }

    private func handle(_ ev: TransportEvent) {
        switch ev {
        case .connecting: link = .connecting
        case .connected: link = .connected
        case .silent(let s): link = .silent(Int(s))
        case .disconnected(let r): link = .disconnected(r)
        case .localNetworkDenied: link = .localNetworkDenied
        case .data(let bytes):
            if case .silent = link { link = .connected }
            for line in framer.feed(bytes) { ingest(line) }
        }
    }

    private func ingest(_ line: String) {
        let t = now
        var valid = false
        let delay = UserDefaults.standard.double(forKey: "linkDelaySec")
        if fusion.config.sourceDelay[sourceName] != delay { fusion.config.sourceDelay = [sourceName: delay, "VDO": delay] }
        switch NMEA.parse(line) {
        case .success(let s):
            valid = true
            health.record(s, source: sourceName, at: t)
            if let d = NMEAStandardDecoder.decode(s) {
                fusion.ingest(d, source: sourceName, at: t)
                if case .vhw(let v) = d, let k = v.stwKnots { stwLast = (k, t) }
                if case .rot(let r) = d, r.valid, let v = r.degPerMin { rotCheck.addROT(v, at: t) }
            }
            else if let pkt = assembler.accept(s),
                    let bits = AISBits(payload: pkt.payload, fillBits: pkt.fillBits),
                    let msg = AISDecoder.decode(bits) {
                if pkt.isOwnShip, case .position(let p) = msg {
                    fusion.ingest(ownAIS: p, source: "VDO", at: t, utcNow: replaying ? nil : Date().timeIntervalSince1970)
                    if let h = p.heading { rotCheck.addHeading(Double(h), at: t) }
                }
                store.ingest(msg, fromOwnChannel: pkt.isOwnShip, at: t)
            }
        case .failure: health.recordBad(at: t)
        }
        if valid { okCount += 1; noteDataArrived() } else { badCount += 1 }
        rawLines.append(RawLine(id: nextID, text: line, valid: valid)); nextID += 1
        if rawLines.count > maxRaw { rawLines.removeFirst(rawLines.count - maxRaw) }
        if let h = recordHandle {
            let rec = RecordLine(monotonic: t, utc: ISO8601DateFormatter().string(from: .now), source: sourceName, raw: line)
            try? h.write(contentsOf: Data((rec.encoded() + "\n").utf8))
        }
    }

    // MARK: 地图帧

    /// 地图与列表取的最新一帧：本船快照 + 目标评估。可在 10 Hz 下调用，纯内存计算。
    func mapFrame(includeTargets: Bool = true) -> MapFrame {
        let t = now
        if includeTargets { store.prune(now: t) }
        let snap = fusion.snapshot(at: t)
        var rows: [TargetRow] = []
        var own: MotionState?
        // 位置 / 速度任一过期则不做本船 CPA 评估，艏向过期按未知处理（FMEA #1，审 P01）
        if let pos = snap.position?.value, snap.position?.fresh == true, snap.velocity?.fresh == true {
            own = MotionState(lat: pos.latitude, lon: pos.longitude,
                              sogKnots: snap.velocity?.value.sogKnots ?? 0, cogDeg: snap.velocity?.value.cogTrue ?? 0,
                              headingDeg: snap.heading?.fresh == true ? snap.heading?.value : nil, dims: ownDims)
            let list = includeTargets ? Array(store.targets.values) : []
            let lines = berthMode ? berthLines() : []
            let berthDist: (AISTarget) -> Double? = { tg in
                guard !lines.isEmpty, let la = tg.lat, let lo = tg.lon else { return nil }
                let f = LocalFrame(lat0: la, lon0: lo)
                return lines.compactMap { $0.signedDistance(from: Vec2(0, 0), in: f).map { abs($0.d) } }.min()
            }
            let assess = Dictionary(uniqueKeysWithValues: RiskAssessor.assess(own: own!, targets: list, berthMode: berthMode, berthDistance: berthDist).map { ($0.mmsi, $0) })
            rows = list.compactMap { tg in
                guard let a = assess[tg.mmsi], let la = tg.lat, let lo = tg.lon else { return nil }
                return TargetRow(target: tg, lat: la, lon: lo, assessment: a, ageSeconds: t - (tg.lastPositionAt ?? tg.lastSeen))
            }.sorted { a, b in
                guard let x = a.assessment, let y = b.assessment else { return a.assessment != nil }
                return x.level != y.level ? x.level > y.level : x.cpa.cpaMeters < y.cpa.cpaMeters
            }
        } else if includeTargets {
            rows = store.targets.values.compactMap { tg in
                guard let la = tg.lat, let lo = tg.lon else { return nil }
                return TargetRow(target: tg, lat: la, lon: lo, assessment: nil, ageSeconds: t - (tg.lastPositionAt ?? tg.lastSeen))
            }
        }
        return MapFrame(snapshot: snap, ownMotion: own, rows: rows)
    }

    /// 预测校核喂数：位置 / 速度 / 艏向任一不新鲜即暂停（不拿旧值比）；ROT 须新鲜且时龄 ≤ 15 s。
    private func updatePredictionCheck() {
        let s = snapshot
        let ok = s.position?.fresh == true && s.velocity?.fresh == true && s.heading?.fresh == true
        guard ok, let p = s.position?.value, let v = s.velocity?.value, let sog = v.sogKnots, let cog = v.cogTrue else {
            predCheck.update(now: now, lat: 0, lon: 0, sogKnots: 0, cogDeg: 0, headingDeg: nil, rotDegPerMin: nil, valid: false)
            if predictionSummary != nil { predictionSummary = predCheck.summary }
            return
        }
        var rot: Double?
        if let r = s.rot, r.fresh, case .degPerMin(let d) = r.value { rot = OwnShipGraphics.usableROT(d, ageSeconds: r.ageSeconds) }
        predCheck.update(now: now, lat: p.latitude, lon: p.longitude, sogKnots: sog, cogDeg: cog, headingDeg: s.heading?.value, rotDegPerMin: rot, valid: true)
        let sum = predCheck.summary
        if sum != predictionSummary { predictionSummary = sum }
    }

    /// 靠泊计算输入：位置 / 速度 / 艏向任一不新鲜则返回 nil 并给出原因（不得用旧值填充）；ROT 不新鲜按「无 ROT」降级。
    func berthInput() -> (input: BerthInput?, reason: String?) {
        let s = fusion.snapshot(at: now)
        guard let dims = ownDims else { return (nil, "未设置本船尺寸") }
        guard let p = s.position, p.fresh else { return (nil, "位置过期") }
        guard let v = s.velocity, v.fresh, let sog = v.value.sogKnots, let cog = v.value.cogTrue else { return (nil, "航速 / 航向过期") }
        guard let h = s.heading, h.fresh else { return (nil, "艏向过期") }
        let rot = (s.rot?.fresh == true) ? s.rot?.value : nil
        let rotOrigin = (s.rot?.fresh == true ? s.rot?.origin : nil) ?? .ownAIS
        var grade: BerthPrecision = (h.origin == .ownAIS && rotOrigin == .ownAIS) ? .aisLevel : .uncalibrated
        // 终端级：终端 ROT 在线，且零偏校核已收敛并在容差内（SPEC 审 P08）
        if rotOrigin == .terminalROT, case .converged(_, _, true) = rotCheck.evaluate(at: now) { grade = .terminalLevel }
        return (BerthInput(lat: p.value.latitude, lon: p.value.longitude, sogKnots: sog, cogDeg: cog, headingDeg: h.value, rot: rot,
                           rotSigmaDegPerMin: s.rotSigmaDegPerMin, dims: dims, precision: grade), nil)
    }

    private func refreshTerminal() {
        let t = now
        healthRows = health.rows(at: t)
        checksumCounts = health.errorCounts(at: t)
        checksumAlarm = health.checksumAlarm(at: t)
        proprietaryHints = health.proprietary.keys.sorted().map { k in "P\(k)（\(health.proprietary[k] ?? 0) 条）" + (ProprietaryRegistry.manufacturer(of: k).map { " · \($0)" } ?? " · 未识别，原样见监视页") }
        crossIssues = fusion.crossCheck(at: t)
        rotBias = rotCheck.evaluate(at: t)
        refreshOwnStatic()
        // 本船识别：收不到 VDO 位置 / 艏向时，用 COG 近似艏向找同船
        let s = snapshot
        if ownCandidate == nil, store.ownMMSI == nil, let p = s.position?.value,
           s.heading?.origin != .ownAIS || s.heading?.fresh != true {
            let hd = s.heading?.value ?? ((s.velocity?.value.sogKnots ?? 0) >= 1 ? s.velocity?.value.cogTrue : nil)
            if let hd { ownCandidate = OwnVesselFinder.candidate(ownLat: p.latitude, ownLon: p.longitude, ownHeadingDeg: hd, targets: Array(store.targets.values), now: t) }
        }
    }

    // MARK: 本船尺寸 / 吃水：默认自动取船上 AIS 的静态报告，手填为备选

    private static func cacheKey(_ mmsi: Int) -> String { "ownStaticCache.\(mmsi)" }
    private static func loadCache(_ mmsi: Int?) -> OwnStatic? {
        guard let mmsi, let d = UserDefaults.standard.data(forKey: cacheKey(mmsi)) else { return nil }
        return try? JSONDecoder().decode(OwnStatic.self, from: d)
    }
    private static func saveCache(_ o: OwnStatic) {
        guard let d = try? JSONEncoder().encode(o) else { return }
        UserDefaults.standard.set(d, forKey: cacheKey(o.mmsi))
        UserDefaults.standard.set(o.mmsi, forKey: "lastOwnMMSI")
    }

    /// 把本船库里的静态报告同步到界面状态，并按 MMSI 写缓存（不碰用户的手填值）。
    private func refreshOwnStatic() {
        guard let o = store.ownStatic, o != ownStaticInfo else { return }
        ownStaticInfo = o
        Self.saveCache(o)
    }

    /// 尺寸 / 吃水的有效值与来源。自动模式：本次 AIS → 该 MMSI 缓存 → 手填 → 内置默认；手动模式：只用手填值。
    var profile: OwnShipProfile.Resolved {
        let u = UserDefaults.standard
        let mode = ProfileMode(rawValue: u.string(forKey: "ownProfileMode") ?? "") ?? .auto
        let mmsi = ownStaticInfo?.mmsi ?? store.ownMMSI ?? (u.object(forKey: "lastOwnMMSI") as? Int)
        return OwnShipProfile.resolve(mode: mode, live: ownStaticInfo, cached: Self.loadCache(mmsi),
                                      manualDims: OwnShipDims.current, manualDraught: u.object(forKey: "ukcDraft") as? Double ?? 10,
                                      manualSet: OwnShipDims.isSet)
    }

    /// 用户确认候选为本船：隐藏该目标，并把其 AIS 尺寸回填为建议值（仍可在设置页手动改）。
    func adoptOwnCandidate() {
        guard let c = ownCandidate, let t = store.adoptAsOwn(mmsi: c.mmsi) else { return }
        if let d = t.dims {   // 作为该 MMSI 的缓存，自动模式下按「缓存」采用；不覆盖手填值
            Self.saveCache(OwnStatic(mmsi: c.mmsi, name: t.name, shipType: t.shipType, dims: d, updatedAt: now))
        }
        ownMMSINote = "已认定 MMSI \(c.mmsi)\(t.name.map { "（\($0)）" } ?? "") 为本船" + (t.dims != nil ? "，尺寸来自其 AIS 静态报告（自动模式下按「缓存」采用），请核对" : "")
        ownCandidate = nil
    }
    func dismissOwnCandidate() { ownCandidate = nil }

    /// 本船尺寸有效值（见 `profile`）；从未取到也未手填时为演示默认值 ≈ 190 m × 32 m。
    var ownDims: ShipDimensions? { profile.dims }
}

struct TargetRow: Identifiable {
    var id: Int { target.mmsi }
    let target: AISTarget
    let lat: Double, lon: Double
    let assessment: TargetAssessment?
    let ageSeconds: Double
}

struct MapFrame {
    let snapshot: OwnShipSnapshot
    let ownMotion: MotionState?
    let rows: [TargetRow]
}
