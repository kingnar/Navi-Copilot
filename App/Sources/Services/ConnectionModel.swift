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

enum TransportKindSelection: String, CaseIterable, Identifiable {
    case tcp, udp, ble
    var id: String { rawValue }
    var title: String {
        switch self { case .tcp: "TCP"; case .udp: "UDP 单播"; case .ble: "BLE 蓝牙" }
    }
}

/// 数据源连接与监视的 UI 模型。实时高速流在内部环形缓冲消化，对界面只暴露 2 Hz 节流后的快照。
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
    var demoRunning = false
    var useUDP: Bool { transportKind == .udp }
    var transportKind: TransportKindSelection = .tcp
    /// 日志回放接管了数据源（含加载中 / 暂停 / 已结束）。此期间实时源全部暂停、录制暂停。
    var replaying = false
    var replayLoading = false
    var replayPaused = false
    var replayEnded = false
    var replaySpeed: Double = 1.0
    var replayLoop = false {
        didSet { replayEngine.loop = replayLoop }
    }
    var replayProgressFraction: Double = 0
    var replayElapsed: Double = 0
    var replayTotal: Double = 0
    var replayUTC: String?
    var replayTitle = ""
    /// 一次性提示（「回放已停止 · 实时源已恢复」等），数秒后自动消失。
    var replayNotice: String?
    /// 引航终端专有状态（电量 / 心跳等），与「本船识别」提示分开显示。
    var ppuStatusNote: String?
    /// 「录制数据」与日志库（界面直接观察这两个对象）。
    let recorder = LogRecorder()
    let library = LogLibrary()
    /// 2 Hz 节流后的目标评估（列表用）；地图用 `mapFrame()` 自取最新值。
    var rows: [TargetRow] = []
    var atonTargets: [AISTarget] = []
    var safetyBroadcasts: [(mmsi: Int, text: String, at: Double)] = []
    var berthMode = false
    /// 泊位线来源（由界面注入）：用于系泊抑制中「距任一泊位线 < 50 m」的判据（审 P10）
    var berthLines: () -> [BerthLine] = { [] }
    /// 对水航速（VHW / VBW，10 s 内有效），nil = 无。
    var stwKnots: Double?
    @ObservationIgnored private var stwLast: (v: Double, t: Double)?
    /// 船桥辅助传感器（DPT/DBT 水深、MWV 风速风向、RSA 舵角、GST 定位精度、VBW 双轴速度，10 s 内有效）。
    var bridgeDepthMeters: Double?
    var bridgeWind: (angleDeg: Double, speedKnots: Double, isTrue: Bool)?
    var bridgeRudderDeg: Double?
    var gnssSigmaMeters: Double?
    @ObservationIgnored private var depthLast: (v: Double, t: Double)?
    @ObservationIgnored private var windLast: (v: (Double, Double, Bool), t: Double)?
    @ObservationIgnored private var rudderLast: (v: Double, t: Double)?
    @ObservationIgnored private var gstLast: (v: Double, t: Double)?

    // 停船估算 & 锚泊值班 & EBL/VRM 标点
    var stoppingEstimate: StoppingEstimate?
    @ObservationIgnored private var stoppingEstimator = StoppingEstimator(windowSeconds: 60)
    var anchorWatch = AnchorWatchConfig()
    var anchorStatus: AnchorWatchStatus?
    /// 锚更启用失败的原因（一次性提示，用户可关闭）；nil 表示无。与「数据失效」分开，避免被 0.5 s 循环清掉（审核 C-04）。
    var anchorStartError: String?
    /// 锚更开启但本船位置过期 / 缺失：派生状态，条件消失前横幅常驻。演示 / 回放中不评估锚更，故不报。
    var anchorDataLost: Bool { anchorWatch.active && pipelineMode == .live && snapshot.position?.fresh != true }
    var eblTarget: (lat: Double, lon: Double)?

    // BLE 蓝牙插头与第二路（Extra）并发数据源
    var bleScanning = false
    var blePlugs: [DiscoveredBLEPlug] = []
    var bleMessage: String?
    var selectedBLEID: UUID?
    @ObservationIgnored private let bleSource = BLEPilotSource()

    var extraEnabled = false
    var extraHost = "192.168.2.1"
    var extraPort = "8888"
    var extraUseUDP = false
    var extraLink: LinkState = .idle
    @ObservationIgnored private var extraTask: Task<Void, Never>?
    @ObservationIgnored private var extraFramer = LineFramer()

    // 插头自动扫描 & 登轮提示 & 双天线实测偏移
    /// 首次 TCP 连接且用户尚未决定是否允许主动 AIS 查询：ContentView 据此弹窗。
    var queryConsentNeeded = false
    var scanning = false
    var discoveredPlugs: [DiscoveredPlug] = []
    var scanMessage: String?
    var boardingBanner: String?
    var dualAntennaEstimate: DualAntennaEstimator.Estimate?
    @ObservationIgnored private var dualEstimator = DualAntennaEstimator()
    @ObservationIgnored private var lastObservedMMSI: Int?
    @ObservationIgnored private var activeOutbound: AsyncStream<Data>.Continuation?
    @ObservationIgnored private var staticRetryTask: Task<Void, Never>?
    @ObservationIgnored private var boardingDismissTask: Task<Void, Never>?
    @ObservationIgnored private var autoConnectDone = false
    @ObservationIgnored private var rememberedSavedForLink = false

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
    @ObservationIgnored private var health = SourceHealth()
    @ObservationIgnored private var rotCheck = RotBiasCheck()
    @ObservationIgnored private let replayEngine = ReplayEngine()
    @ObservationIgnored private var replayNoticeTask: Task<Void, Never>?
    @ObservationIgnored private var liveBeforeReplay: LiveSnapshot?
    @ObservationIgnored private var lastDemoTargets = 0
    @ObservationIgnored private var cachedFusionConfig = SensorPrefs.buildFusionConfig()
    @ObservationIgnored private var configObserver: NSObjectProtocol?
    private(set) var prefsRevision = 0

    private let maxRaw = 300
    @ObservationIgnored private var rawRing: [RawLine] = []
    @ObservationIgnored private var liveOKCount = 0
    @ObservationIgnored private var liveBadCount = 0
    @ObservationIgnored private var rawDirty = false
    // 以下均为每句 NMEA 都会改写的内部状态：不入 Observation（审核 S2-5），界面只读 2 Hz 同步出来的快照。
    @ObservationIgnored private var nextID = 0
    @ObservationIgnored private var framer = LineFramer()
    @ObservationIgnored private var assembler = AISAssembler()
    @ObservationIgnored private var fusion = OwnShipFusion()
    @ObservationIgnored private var store = AISTargetStore()
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var uiTask: Task<Void, Never>?
    @ObservationIgnored private var demoServer: EmitterServer?
    @ObservationIgnored private let clockStart = ContinuousClock.now
    @ObservationIgnored private var sourceName = "plug"

    /// 全系统统一单调时间（回放时返回日志内物理时钟，确保倍速物理保真）。
    var now: Double {
        replayEngine.isTimebaseActive ? replayEngine.simulatedTime : clockStart.duration(to: .now).inSeconds
    }

    init() {
        cachedFusionConfig = SensorPrefs.buildFusionConfig()
        configObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.cachedFusionConfig = SensorPrefs.buildFusionConfig()
                self?.profileCache = nil
                self?.prefsRevision &+= 1
            }
        }
        bleSource.onScanUpdate = { [weak self] list in self?.blePlugs = list }
        bleSource.onStateMessage = { [weak self] msg in self?.bleMessage = msg; self?.bleScanning = (msg.contains("正在扫描")) }
        replayEngine.onLine = { [weak self] rec in
            guard let self else { return }
            self.ingest(rec.raw, at: rec.monotonic, sourceOverride: rec.source)   // 不改写 sourceName，恢复实时源后名称不会残留日志来源（审核 N-17）
        }
        // seek / 循环重启：回放时基的观测一条不留
        replayEngine.onReset = { [weak self] in
            guard let self else { return }
            self.resetPipeline(); self.clear()
        }
        replayEngine.onProgress = { [weak self] in self?.syncReplayProgress() }
        replayEngine.onPhase = { [weak self] phase in
            guard let self else { return }
            self.replayPaused = (phase == .paused)
            self.replayEnded = (phase == .ended)
            self.syncReplayProgress()
        }
    }

    func applyPreset(_ p: DevicePreset) {
        host = p.host ?? host
        port = String(p.port)
        sourceName = p.name
        transportKind = (p.transport == .udp) ? .udp : .tcp
    }

    func connect() {
        if transportKind == .ble {
            guard let id = selectedBLEID else { link = .disconnected("请先扫描并选择一个 BLE 插头"); return }
            sourceName = blePlugs.first(where: { $0.id == id })?.name ?? "BLE"
            start(bleSource.connect(id: id))
            return
        }
        guard let p = UInt16(port), !host.isEmpty else { link = .disconnected("地址或端口无效"); return }
        if transportKind == .udp {
            sourceName = "UDP \(p)"
            start(UDPSource.events(.init(port: p)))
        } else {
            var cfg = TCPSourceConfig(host: host, port: p)
            // 主动 AIS 静态查询（$ECAIQ）默认关闭：写入可能经插头转发到船载 AIS 总线，须用户明确同意（审核 N-14）。
            // 回环地址（本机演示船）无风险，直接允许；其余首次连接弹窗询问，选择后记住。
            let loop = DevicePresets.isLoopback(host)
            if !loop && !SensorPrefs.allowActiveAISQueryDecided { queryConsentNeeded = true }
            let allowQueryInSession = loop || SensorPrefs.allowActiveAISQuery
            if allowQueryInSession {
                cfg.onReadyPayloads = [Data(NMEAQuery.querySSD.utf8), Data(NMEAQuery.queryVSD.utf8)]
            }
            let (outStream, outCont) = AsyncStream<Data>.makeStream()
            activeOutbound = outCont
            start(TCPSource.events(cfg, outbound: outStream))   // 出站通道始终保留，手动「立即查询」与同意后补发要用
            if allowQueryInSession { scheduleStaticRetry() }
        }
    }

    /// 用户在首连弹窗里的选择；同意后立即补发一次查询。
    func resolveQueryConsent(allow: Bool) {
        SensorPrefs.allowActiveAISQuery = allow
        queryConsentNeeded = false
        if allow, isLive { queryAISStaticNow(); scheduleStaticRetry() }
    }

    func startBLEScan() {
        bleScanning = true
        bleSource.startScan()
    }

    func connectBLE(_ plug: DiscoveredBLEPlug) {
        selectedBLEID = plug.id
        transportKind = .ble
        sourceName = plug.name
        start(bleSource.connect(id: plug.id))
    }

    func connectExtra() {
        guard !replaying else { extraLink = .disconnected("回放中不可连接辅助源"); return }
        guard let p = UInt16(extraPort), !extraHost.isEmpty else { extraLink = .disconnected("辅助源地址或端口无效"); return }
        extraTask?.cancel()
        extraFramer = LineFramer()
        let events: AsyncStream<TransportEvent> = extraUseUDP
            ? UDPSource.events(.init(port: p))
            : TCPSource.events(TCPSourceConfig(host: extraHost, port: p))
        extraTask = Task { [weak self] in
            for await ev in events {
                guard let self, !Task.isCancelled else { return }
                switch ev {
                case .connecting: self.extraLink = .connecting
                case .connected: self.extraLink = .connected
                case .silent(let s): self.extraLink = .silent(Int(s))
                case .disconnected(let r): self.extraLink = .disconnected(r)
                case .localNetworkDenied: self.extraLink = .localNetworkDenied
                case .data(let bytes):
                    if self.replaying { continue }      // 回放期间绝不让实时辅助源混入回放管线（审核 S1-1）
                    if case .silent = self.extraLink { self.extraLink = .connected }
                    let ts = self.now
                    for line in self.extraFramer.feed(bytes) {
                        self.ingest(line, at: ts, sourceOverride: "extra")
                    }
                }
            }
        }
    }

    func disconnectExtra() {
        extraTask?.cancel(); extraTask = nil
        extraLink = .idle
    }

    private func scheduleStaticRetry() {
        staticRetryTask?.cancel()
        staticRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled, self.isLive else { return }
            let missingDims = self.ownStaticInfo?.dims == nil
            let missingDraft = self.ownStaticInfo?.draughtMetres == nil
            if missingDims { self.activeOutbound?.yield(Data(NMEAQuery.querySSD.utf8)) }
            if missingDraft { self.activeOutbound?.yield(Data(NMEAQuery.queryVSD.utf8)) }
        }
    }

    /// 手动/重新发送 IEC 61162-1 静态查询（`$ECAIQ,SSD` / `$ECAIQ,VSD`）。
    func queryAISStaticNow() {
        guard !useUDP, !demoRunning, !replaying else { return }
        activeOutbound?.yield(Data(NMEAQuery.querySSD.utf8))
        activeOutbound?.yield(Data(NMEAQuery.queryVSD.utf8))
    }

    /// 一键并发扫描局域网可用引航插头；发现唯一或明确首选时自动接入。
    func autoScanPlugs(autoConnectBest: Bool = true) {
        guard !scanning else { return }
        scanning = true
        scanMessage = "正在扫描局域网引航插头…"
        discoveredPlugs = []
        Task { [weak self] in
            guard let self else { return }
            let ip = DevicePresets.localWiFiIPv4()
            let rem = RememberedPlug.load(forLocalIPv4: ip).map { ($0.transport, $0.host, $0.port) }
            let found = await PlugAutoScanner.scan(localIPv4: ip, remembered: rem, timeoutSeconds: 2.2)
            self.discoveredPlugs = found
            self.scanning = false
            if found.isEmpty {
                self.scanMessage = "未发现响应的插头，请检查 Wi-Fi 是否连上引航插头热点"
            } else {
                self.scanMessage = "发现 \(found.count) 个可用数据源"
                if autoConnectBest, let best = found.first {
                    self.connect(to: best)
                }
            }
        }
    }

    /// 启动时若尚未连接且当前 Wi-Fi 子网有记忆过的插头，自动尝试静默接回。
    func autoConnectRememberedIfIdle() {
        guard !autoConnectDone else { return }
        autoConnectDone = true
        guard link == .idle, !demoRunning, !replaying else { return }
        let ip = DevicePresets.localWiFiIPv4()
        guard let rem = RememberedPlug.load(forLocalIPv4: ip) else { return }
        host = rem.host ?? host
        port = String(rem.port)
        transportKind = (rem.transport == .udp) ? .udp : .tcp
        sourceName = rem.name
        connect()
    }

    func connect(to plug: DiscoveredPlug) {
        if let h = plug.host { host = h }
        port = String(plug.port)
        transportKind = (plug.transport == .udp) ? .udp : .tcp
        sourceName = plug.name
        connect()
    }

    func startDemo(targets: Int = 0) {
        lastDemoTargets = targets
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
    /// 运行模式：持久化与实船告警副作用的唯一闸门（审核 C-01）。注意与 `isLive`（链路是否在线）无关。
    var pipelineMode: PipelineMode { replaying ? .replay : (demoRunning ? .demo : .live) }
    /// 只有实船模式才允许写本船档案 / 轨迹 / 航线进度 / 录制。
    var allowsLiveSideEffects: Bool { pipelineMode.allowsLiveSideEffects }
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
        staticRetryTask?.cancel(); staticRetryTask = nil
        activeOutbound?.finish(); activeOutbound = nil
        streamTask?.cancel(); streamTask = nil
        extraTask?.cancel(); extraTask = nil; extraLink = .idle
        bleSource.disconnect()
        // 用户主动断开时若在回放：结束回放并清管线，但不恢复实时源
        if replaying { stopReplay(restoreLive: false) }
        // uiTask 保持运行：断开后读数的时龄继续增长并标「过期」，不能冻结成看似新鲜的数字。
        let wasDemo = demoRunning
        demoServer?.stop(); demoServer = nil; demoRunning = false
        // 演示船数据不得在断开后仍以「新鲜」快照留在融合器里，否则切回实船前的窗口内会被写进轨迹 / 档案（审核 C-01）
        if wasDemo { resetPipeline(); clear() }
        // 注意：不在此处停止录制——「录制数据」开关独立于连接，断线 / 后台重连后自动续写（审核 S1-3）
        link = .idle
    }

    func clear() { rawRing.removeAll(); rawLines.removeAll(); liveOKCount = 0; liveBadCount = 0; okCount = 0; badCount = 0 }

    // MARK: 内部

    private func resetPipeline() {
        framer = LineFramer(); assembler = AISAssembler()
        cachedFusionConfig = SensorPrefs.buildFusionConfig()
        fusion = OwnShipFusion(config: cachedFusionConfig)
        snapshot = fusion.snapshot(at: now)   // 切源 / 回放后立即清掉旧快照，别让它在下个 0.5 s 前继续显示为新鲜（审核 N-16）
        profileCache = nil
        store = AISTargetStore(); rows = []; atonTargets = []; safetyBroadcasts = []
        health = SourceHealth(); rotCheck = RotBiasCheck(); predCheck = PredictionCheck(horizon: predCheck.horizon)
        predictionSummary = nil; ownCandidate = nil; ownMMSINote = nil; ownStaticInfo = nil; ppuStatusNote = nil
        dualEstimator.reset(); dualAntennaEstimate = nil; lastObservedMMSI = nil
        stoppingEstimator.reset(); stoppingEstimate = nil; anchorStatus = nil
        rememberedSavedForLink = false
        stwLast = nil; depthLast = nil; windLast = nil; rudderLast = nil; gstLast = nil
        stwKnots = nil; bridgeDepthMeters = nil; bridgeWind = nil; bridgeRudderDeg = nil; gnssSigmaMeters = nil
        uiTask?.cancel()
        uiTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                let curNow = self.now
                self.fusion.config = self.cachedFusionConfig
                self.snapshot = self.fusion.snapshot(at: curNow)
                self.stwKnots = self.stwLast.flatMap { curNow - $0.t < 10 ? $0.v : nil }
                self.bridgeDepthMeters = self.depthLast.flatMap { curNow - $0.t < 10 ? $0.v : nil }
                self.bridgeWind = self.windLast.flatMap { curNow - $0.t < 10 ? $0.v : nil }
                self.bridgeRudderDeg = self.rudderLast.flatMap { curNow - $0.t < 10 ? $0.v : nil }
                self.gnssSigmaMeters = self.gstLast.flatMap { curNow - $0.t < 10 ? $0.v : nil }
                if let v = self.snapshot.velocity, v.fresh, let sog = v.value.sogKnots {
                    self.stoppingEstimate = self.stoppingEstimator.update(sogKnots: sog, at: curNow)
                } else {
                    // 速度不新鲜：不得继续显示旧的停船距离（审核 S2-6）
                    self.stoppingEstimate = nil
                    self.stoppingEstimator.reset()
                }
                self.recorder.refreshStats()
                // 锚更只在实船模式评估；位置过期 / 缺失由 `anchorDataLost` 明示，不在此写提示文本
                if self.pipelineMode == .live, self.anchorWatch.active, let p = self.snapshot.position, p.fresh {
                    self.anchorStatus = AnchorWatch.evaluate(config: self.anchorWatch, lat: p.value.latitude, lon: p.value.longitude)
                } else {
                    self.anchorStatus = nil
                }
                if self.rawDirty {
                    self.rawLines = self.rawRing
                    self.okCount = self.liveOKCount
                    self.badCount = self.liveBadCount
                    self.rawDirty = false
                }
                let mf = self.mapFrame(includeTargets: true)
                self.rows = mf.rows
                self.atonTargets = self.store.targets.values.filter { $0.category == .aton || $0.category == .baseStation }
                self.safetyBroadcasts = self.store.safetyMessages
                self.updatePredictionCheck()
                self.refreshTerminal()
                self.onTick?(self.snapshot)
            }
        }
    }

    // MARK: 日志回放

    /// 回放前的实时源状态：回放结束后据此恢复。
    private struct LiveSnapshot {
        var transport: TransportKindSelection
        var host: String
        var port: String
        var bleID: UUID?
        var wasConnected: Bool
        var wasDemo: Bool
        var demoTargets: Int
        var extraWasOn: Bool
        var hadAnything: Bool { wasConnected || wasDemo || extraWasOn }
    }

    func startReplay(_ session: LogSession, speed: Double) {
        startReplay(urls: session.files, title: session.title, speed: speed)
    }

    func startReplay(urls: [URL], title: String, speed: Double) {
        // 记住回放前的实时源（只在首次进入回放时记；回放中切换文件沿用最早的记录）
        if !replaying, liveBeforeReplay == nil {
            liveBeforeReplay = LiveSnapshot(transport: transportKind, host: host, port: port, bleID: selectedBLEID,
                                            wasConnected: isLive && !demoRunning, wasDemo: demoRunning, demoTargets: lastDemoTargets,
                                            extraWasOn: extraLink != .idle)
        }
        pauseLiveSources()
        recorder.pauseForReplay()
        replayEngine.stop()
        resetPipeline(); clear()
        replaying = true; replayLoading = true; replayEnded = false; replayPaused = false
        replaySpeed = speed; replayTitle = title
        replayProgressFraction = 0; replayElapsed = 0; replayTotal = 0; replayUTC = nil
        link = .connected
        let loop = replayLoop
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.replayEngine.start(urls: urls, speed: speed, loop: loop)
                self.replayLoading = false
                self.syncReplayProgress()
            } catch is CancellationError {
                return                          // 加载期间用户已停止
            } catch {
                self.replayLoading = false
                self.stopReplay(restoreLive: true)
                self.showReplayNotice("回放失败：\(error.localizedDescription)", seconds: 10)
            }
        }
    }

    /// 结束回放。无论是否恢复实时源，都**清空融合与目标库**：回放时基（日志单调秒）的观测不得留到本机时钟下被当成新鲜数据（审核 S0-1）。
    func stopReplay(restoreLive: Bool = true) {
        guard replaying else { return }
        replayEngine.stop()
        endReplayState()
        resetPipeline(); clear()
        link = .idle
        recorder.resumeAfterReplay()
        let snap = liveBeforeReplay
        liveBeforeReplay = nil
        if restoreLive, let snap, snap.hadAnything {
            restoreLiveSources(snap)
            showReplayNotice("回放已停止 · 实时源已恢复")
        } else {
            showReplayNotice("回放已停止")
        }
    }

    func setReplaySpeed(_ speed: Double) {
        replaySpeed = ReplayCursor.clampSpeed(speed)
        replayEngine.setSpeed(replaySpeed)
    }

    func toggleReplayPause() { replayEngine.togglePause() }

    func seekReplay(fraction: Double) { replayEngine.seek(fraction: fraction) }

    /// 「回放已结束」后重播：回到开头。
    func restartReplay() { replayEngine.seek(fraction: 0) }

    private func endReplayState() {
        replaying = false; replayLoading = false; replayPaused = false; replayEnded = false
        replayProgressFraction = 0; replayElapsed = 0; replayTotal = 0; replayUTC = nil; replayTitle = ""
    }

    private func syncReplayProgress() {
        guard replaying else { return }
        replayProgressFraction = replayEngine.progress
        replayElapsed = replayEngine.elapsedSeconds
        replayTotal = replayEngine.totalSeconds
        replayUTC = replayEngine.currentUTC
        replaySpeed = replayEngine.speed
    }

    /// 暂停全部实时源（主源 / BLE / 演示船 / 辅助源）。
    private func pauseLiveSources() {
        staticRetryTask?.cancel(); staticRetryTask = nil
        activeOutbound?.finish(); activeOutbound = nil
        streamTask?.cancel(); streamTask = nil
        extraTask?.cancel(); extraTask = nil; extraLink = .idle
        bleSource.disconnect()
        demoServer?.stop(); demoServer = nil; demoRunning = false
    }

    private func restoreLiveSources(_ snap: LiveSnapshot) {
        if snap.wasDemo {
            startDemo(targets: snap.demoTargets)
        } else if snap.wasConnected {
            transportKind = snap.transport
            host = snap.host; port = snap.port
            selectedBLEID = snap.bleID
            connect()
        }
        if snap.extraWasOn { connectExtra() }
    }

    private func showReplayNotice(_ text: String, seconds: Double = 6) {
        replayNotice = text
        replayNoticeTask?.cancel()
        replayNoticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.replayNotice = nil }
        }
    }

    private func start(_ events: AsyncStream<TransportEvent>) {
        streamTask?.cancel()
        // 在回放中又连接实时源：结束回放（清空回放时基数据），实时管线从空白开始
        if replaying { replayEngine.stop(); endReplayState(); recorder.resumeAfterReplay(); liveBeforeReplay = nil }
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
            let ts = now
            for line in framer.feed(bytes) { ingest(line, at: ts) }
        }
    }

    private func ingest(_ line: String, at timestamp: Double, sourceOverride: String? = nil) {
        let t = timestamp
        let src = sourceOverride ?? sourceName
        var valid = false
        fusion.config = cachedFusionConfig
        let wallUTC = replaying ? nil : Date().timeIntervalSince1970
        switch NMEA.parse(line) {
        case .success(let s):
            valid = true
            health.record(s, source: src, at: t)
            if let d = NMEAStandardDecoder.decode(s) {
                fusion.ingest(d, source: src, at: t, utcNow: wallUTC)
                switch d {
                case .vhw(let v): if let k = v.stwKnots { stwLast = (k, t) }
                case .vbw(let v): if v.waterValid, let wl = v.waterLongKnots { stwLast = (wl, t) }
                case .gst(let g): if let r = g.rmsMeters ?? g.latSigma { gstLast = (r, t) }
                case .rot(let r): if r.valid, let v = r.degPerMin { rotCheck.addROT(v, at: t) }
                case .ssd(let ssd): store.ingest(ssd: ssd, at: t)
                case .vsd(let vsd): store.ingest(vsd: vsd, at: t)
                case .dpt(let dpt):
                    let total = dpt.depthMeters + (dpt.offsetMeters ?? 0)
                    depthLast = (total, t)
                case .dbt(let dbt):
                    if let m = dbt.depthMeters { depthLast = (m, t) }
                case .mwv(let mwv):
                    if mwv.valid, let ang = mwv.angleDeg, let spd = mwv.speedKnots {
                        windLast = ((ang, spd, mwv.isTrue), t)
                    }
                case .rsa(let rsa):
                    if let deg = rsa.starboardOrSingleDeg ?? rsa.portDeg { rudderLast = (deg, t) }
                default: break
                }
            } else if s.isProprietary, let ps = ProprietaryDecoder.decode(s) {
                if let note = ps.note {
                    ppuStatusNote = "\(ps.vendor)：\(note)"
                }
            }
            else if let pkt = assembler.accept(s, at: t),
                    let bits = AISBits(payload: pkt.payload, fillBits: pkt.fillBits),
                    let msg = AISDecoder.decode(bits) {
                if pkt.isOwnShip {
                    let pos: AISPosition? = switch msg {
                    case .position(let p): p
                    case .classBExtended(let e): e.position
                    default: nil
                    }
                    if let p = pos {
                        fusion.ingest(ownAIS: p, source: "VDO", at: t, utcNow: wallUTC)
                        if let h = p.heading { rotCheck.addHeading(Double(h), at: t) }
                    }
                }
                store.ingest(msg, fromOwnChannel: pkt.isOwnShip, at: t)
            }
        case .failure: health.recordBad(at: t)
        }
        if valid {
            liveOKCount += 1
            noteDataArrived()
            if !rememberedSavedForLink, liveOKCount >= 2, !demoRunning, !replaying, transportKind != .ble, let p = UInt16(port) {
                rememberedSavedForLink = true
                let ip = DevicePresets.localWiFiIPv4()
                RememberedPlug.save(RememberedPlug(transport: useUDP ? .udp : .tcp, host: useUDP ? nil : host, port: p, name: sourceName), forLocalIPv4: ip)
            }
        } else { liveBadCount += 1 }
        rawRing.append(RawLine(id: nextID, text: line, valid: valid)); nextID += 1
        if rawRing.count > maxRaw { rawRing.removeFirst(rawRing.count - maxRaw) }
        rawDirty = true
        if allowsLiveSideEffects { recorder.record(monotonic: t, source: src, raw: line) }   // 演示 / 回放数据不进日志库（审核 C-01）
    }

    // MARK: 地图帧

    /// 地图与列表取的最新一帧：本船快照 + 目标评估。可在 10 Hz 下调用，纯内存计算。
    func mapFrame(includeTargets: Bool = true) -> MapFrame {
        let t = now
        if includeTargets { store.prune(now: t) }
        let snap = fusion.snapshot(at: t)
        var rows: [TargetRow] = []
        var own: MotionState?
        // 位置 / 速度任一过期则不做本船 CPA 评估，艏向过期按未知处理；缺 SOG 或在航缺 COG 不得伪造 0 / 000°（FMEA #1，审 P01 / #2）
        let ownHeading = snap.heading?.fresh == true ? snap.heading?.value : nil
        // COG 缺失时仅在近乎静止（< 0.5 kn）才可评估，且按静止（SOG = 0）处理，方向无意义，不编造 000°（审核 C-11）
        let ownVector: (sog: Double, cog: Double)? = {
            guard let v = snap.velocity, v.fresh, let sog = v.value.sogKnots else { return nil }
            if let c = v.value.cogTrue { return (sog, c) }
            return sog < 0.5 ? (0, ownHeading ?? 0) : nil
        }()
        let vesselTargets = includeTargets ? store.targets.values.filter { $0.category == .vessel || $0.category == .sarAircraft } : []
        func sortRows(_ a: TargetRow, _ b: TargetRow) -> Bool {
            switch (a.assessment, b.assessment) {
            case let (x?, y?):
                if x.level != y.level { return x.level > y.level }
                if x.cpa.cpaMeters != y.cpa.cpaMeters { return x.cpa.cpaMeters < y.cpa.cpaMeters }
                return a.target.mmsi < b.target.mmsi
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.target.mmsi < b.target.mmsi
            }
        }
        if let pos = snap.position?.value, snap.position?.fresh == true,
           let vec = ownVector {
            own = MotionState(lat: pos.latitude, lon: pos.longitude, sogKnots: vec.sog, cogDeg: vec.cog,
                              headingDeg: ownHeading, dims: ownDims)
            let lines = berthMode ? berthLines() : []
            let berthDist: (AISTarget) -> Double? = { tg in
                guard !lines.isEmpty, let la = tg.lat, let lo = tg.lon else { return nil }
                let f = LocalFrame(lat0: la, lon0: lo)
                return lines.compactMap { $0.signedDistance(from: Vec2(0, 0), in: f).map { abs($0.d) } }.min()
            }
            let assess = Dictionary(uniqueKeysWithValues: RiskAssessor.assess(own: own!, targets: vesselTargets, berthMode: berthMode, berthDistance: berthDist, now: t).map { ($0.mmsi, $0) })
            rows = vesselTargets.compactMap { tg in
                // 运动未知或位置过期的目标不会出现在 assess 结果中：保留行但 assessment=nil，界面显示「未评估」而非「远离」
                guard let la = tg.lat, let lo = tg.lon else { return nil }
                return TargetRow(target: tg, lat: la, lon: lo, assessment: assess[tg.mmsi], ageSeconds: t - (tg.lastPositionAt ?? tg.lastSeen))
            }.sorted(by: sortRows)
        } else if includeTargets {
            rows = vesselTargets.compactMap { tg in
                guard let la = tg.lat, let lo = tg.lon else { return nil }
                return TargetRow(target: tg, lat: la, lon: lo, assessment: nil, ageSeconds: t - (tg.lastPositionAt ?? tg.lastSeen))
            }.sorted(by: sortRows)
        }
        return MapFrame(snapshot: snap, ownMotion: own, rows: rows)
    }

    func stopAnchorWatch() {
        anchorWatch.active = false
        anchorStatus = nil
        anchorStartError = nil
    }

    /// 调整出链长度（m）：警戒半径同量联动，保留用户手动微调的裕度；结果记住供下次默认（审核 C-05）。
    func adjustAnchorScope(by delta: Double) {
        guard anchorWatch.active else { return }
        let old = anchorWatch.scopeMeters
        let new = min(400, max(20, old + delta))
        guard new != old else { return }
        anchorWatch.scopeMeters = new
        anchorWatch.alarmRadiusMeters = min(2000, max(20, anchorWatch.alarmRadiusMeters + (new - old)))
        UserDefaults.standard.set(new, forKey: "anchorScopeMeters")
    }

    /// 下次开启锚更时的默认出链长度（m）：上次调整值，缺省 80 m。
    static var defaultAnchorScopeMeters: Double {
        let v = UserDefaults.standard.object(forKey: "anchorScopeMeters") as? Double ?? 80
        return v.isFinite ? min(400, max(20, v)) : 80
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
        guard let v = s.velocity, v.fresh, var sog = v.value.sogKnots, var cog = v.value.cogTrue else { return (nil, "航速 / 航向过期") }
        guard let h = s.heading, h.fresh else { return (nil, "艏向过期") }
        let rot = (s.rot?.fresh == true) ? s.rot?.value : nil
        // F-03：跨源位置与速度天线刚体运动学折算
        if p.origin != v.origin, let aisD = ownStaticInfo?.dims, let rotDeg: Double = {
            if case .degPerMin(let d)? = rot { return d }; return nil
        }() {
            // `dims` 的参考点是「位置源天线」；速度源天线须单独取：VDO = AIS 天线，其余 = PPU 天线
            // （位置为 VDO、速度为 GNSS 时，`dims` 是 AIS 天线，不能当作速度天线）。
            let ppuDims = profile(positionOrigin: .gnss).effectiveDims ?? dims
            let velDims = v.origin == .ownAIS ? aisD : ppuDims
            let posDims = p.origin == .ownAIS ? aisD : ppuDims
            let tr = ShipKinematics.translateVelocity(sogKnots: sog, cogDeg: cog, headingDeg: h.value, rotDegPerMin: rotDeg, fromVelDims: velDims, toPosDims: posDims)
            sog = tr.sogKnots; cog = tr.cogDeg
        }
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
        updateDualAntennaEstimate()
        // 本船识别：收不到 VDO 位置 / 艏向时，支持航行矢量匹配与靠泊静止匹配
        let s = snapshot
        if ownCandidate == nil, store.ownMMSI == nil, let p = s.position?.value,
           s.heading?.origin != .ownAIS || s.heading?.fresh != true {
            let hd = s.heading?.fresh == true ? s.heading?.value : nil
            let sog = s.velocity?.fresh == true ? s.velocity?.value.sogKnots : nil
            let cog = s.velocity?.fresh == true ? s.velocity?.value.cogTrue : nil
            ownCandidate = OwnVesselFinder.candidate(ownLat: p.latitude, ownLon: p.longitude,
                                                     ownHeadingDeg: hd, ownSogKnots: sog, ownCogDeg: cog,
                                                     targets: Array(store.targets.values), now: t)
        }
    }

    // MARK: 本船尺寸 / 吃水：默认自动取船上 AIS 的静态报告（+ MMSI 多船库），手填为分项备选

    private func updateDualAntennaEstimate() {
        guard let gnss = snapshot.latestGNSSPosition,
              let ais = snapshot.latestAISPosition,
              let hdg = snapshot.heading, hdg.fresh,
              let aisDims = ownStaticInfo?.dims ?? OwnShipStore.shared.record(for: currentOwnMMSI)?.aisStatic.dims else {
            return
        }
        let rotVal: Double? = {
            if let r = snapshot.rot, r.fresh, case .degPerMin(let v) = r.value { return v }
            return nil
        }()
        let sog = snapshot.velocity?.fresh == true ? snapshot.velocity?.value.sogKnots : nil
        dualAntennaEstimate = dualEstimator.add(gnss: gnss, ais: ais, headingDeg: hdg.value,
                                                aisDims: aisDims, sogKnots: sog, rotDegPerMin: rotVal)
    }

    /// 一键采纳双天线实测推算出的 PPU 天线船体偏移，写入该 MMSI 档案（不改动船载 AIS 静态）。
    func adoptEstimatedPPUOffset() {
        // 演示 / 回放中的船不是实船，不得写入档案库与天线偏好（审核 C-01）
        guard allowsLiveSideEffects else { ownMMSINote = "演示 / 回放中不保存本船档案"; return }
        guard let est = dualAntennaEstimate, let mmsi = currentOwnMMSI else { return }
        OwnShipStore.shared.setPPUOffset(est.estimatedPPUDims, for: mmsi)
        UserDefaults.standard.set(AntennaMode.followPositionSource.rawValue, forKey: "ownAntennaMode")
    }

    /// 把本船库里的静态报告同步到界面状态，并处理 MMSI 换船登轮重置与多船档案库写入。
    private func refreshOwnStatic() {
        if let mmsi = store.ownMMSI, mmsi != lastObservedMMSI {
            let isSwitch = lastObservedMMSI != nil
            lastObservedMMSI = mmsi
            if isSwitch {
                fusion = OwnShipFusion(config: SensorPrefs.buildFusionConfig())
                rotCheck = RotBiasCheck()
                predCheck = PredictionCheck(horizon: predCheck.horizon)
                predictionSummary = nil
                dualEstimator.reset()
                dualAntennaEstimate = nil
                ownCandidate = nil
            }
            if !demoRunning {
                let rec = OwnShipStore.shared.record(for: mmsi)
                showBoardingBanner(mmsi: mmsi, staticInfo: store.effectiveOwnStatic ?? rec?.aisStatic)
            }
        }
        guard let o = store.effectiveOwnStatic, o != ownStaticInfo else { return }
        let wasMissing = ownStaticInfo == nil
        ownStaticInfo = o
        if o.mmsi > 0 && allowsLiveSideEffects { OwnShipStore.shared.upsertAIS(o) }
        if wasMissing && !demoRunning && o.mmsi > 0 {
            showBoardingBanner(mmsi: o.mmsi, staticInfo: o)
        }
    }

    private func showBoardingBanner(mmsi: Int, staticInfo: OwnStatic?) {
        var parts = ["已识别本船"]
        if let n = staticInfo?.name { parts.append(n) }
        parts.append("MMSI \(mmsi)")
        if let d = staticInfo?.dims { parts.append(String(format: "%.0f×%.0f m", d.length, d.beam)) }
        if let dr = staticInfo?.draughtMetres { parts.append(String(format: "AIS 吃水 %.1f m（请核对引航卡）", dr)) }
        boardingBanner = parts.joined(separator: " · ")
        boardingDismissTask?.cancel()
        boardingDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.boardingBanner = nil }
        }
    }

    func dismissBoardingBanner() {
        boardingDismissTask?.cancel()
        boardingBanner = nil
    }

    /// 尺寸 / 天线 / 吃水的有效值与分项来源。
    var profile: OwnShipProfile.Resolved { profile(positionOrigin: snapshot.position?.origin) }

    /// 按指定位置源解析本船尺寸：`dims` 的参考点随位置源变化（VDO = AIS A/B/C/D；GNSS = PPU 偏移，无标定则沿用 AIS）。
    func profile(positionOrigin: Origin?) -> OwnShipProfile.Resolved {
        _ = prefsRevision
        // 10 Hz 的 mapFrame 会反复调用且内部读多项 UserDefaults：同键 1 s 内复用（审核 N-18；手改尺寸最迟 1 s 生效）
        let key = "\(String(describing: positionOrigin))|\(ownStaticInfo?.updatedAt ?? 0)|\(demoRunning)|\(store.ownMMSI ?? 0)"
        let t = ProcessInfo.processInfo.systemUptime
        if let c = profileCache, c.key == key, t - c.at < 1 { return c.value }
        let v = resolveProfile(positionOrigin: positionOrigin)
        profileCache = (key, t, v)
        return v
    }
    @ObservationIgnored private var profileCache: (key: String, at: Double, value: OwnShipProfile.Resolved)?

    private func resolveProfile(positionOrigin: Origin?) -> OwnShipProfile.Resolved {
        let u = UserDefaults.standard
        var mmsi = ownStaticInfo?.mmsi.nilIfZero ?? store.ownMMSI
        // 本次尚未识别本船时，只在时间窗内沿用「上次船舶」，并标注未确认；超窗视为已换船，不再套用旧船尺寸（审核 C-02）
        var unconfirmed = false
        if mmsi == nil, !demoRunning, let last = u.object(forKey: "lastOwnMMSI") as? Int,
           last != ScenarioSentences.demoOwnMMSI,
           let r = OwnShipStore.shared.record(for: last),
           OwnShipFallback.allowed(lastSeenUnix: r.lastSeenUnix, nowUnix: Date().timeIntervalSince1970) {
            mmsi = last; unconfirmed = true
        }
        // 旧版本曾把演示船写进档案库：实船模式下一律不采用演示船记录，防止 200×32 m 幽灵尺寸进入靠泊计算（审核 C-02）
        let rec = (!demoRunning && mmsi == ScenarioSentences.demoOwnMMSI) ? nil : OwnShipStore.shared.record(for: mmsi)
        return OwnShipProfile.resolve(
            dimsMode: OwnShipDims.dimsMode,
            draughtMode: OwnShipDims.draughtMode,
            antennaMode: OwnShipDims.antennaMode,
            positionOrigin: positionOrigin,
            live: ownStaticInfo,
            record: rec,
            manualDims: OwnShipDims.current,
            manualDraught: OwnShipDims.manualDraught,
            manualDimsSet: OwnShipDims.isSet,
            manualDraughtSet: OwnShipDims.isDraughtSet,
            manualPPUOffset: OwnShipDims.manualPPUOffset,
            allowDemoDefault: demoRunning,
            recordConfirmed: !unconfirmed
        )
    }

    /// 用户确认候选为本船：隐藏该目标，并把其 AIS 尺寸存入档案库（不覆盖手填底稿）。
    func adoptOwnCandidate() {
        guard allowsLiveSideEffects else { ownMMSINote = "演示 / 回放中不保存本船档案"; return }
        guard let c = ownCandidate, let t = store.adoptAsOwn(mmsi: c.mmsi) else { return }
        let st = OwnStatic(mmsi: c.mmsi, name: t.name, callsign: t.callsign, imo: t.imo, shipType: t.shipType,
                           dims: t.dims, draughtMetres: t.draughtMetres, destination: t.destination, updatedAt: now)
        OwnShipStore.shared.upsertAIS(st)
        ownStaticInfo = st
        ownMMSINote = "已认定 MMSI \(c.mmsi)\(t.name.map { "（\($0)）" } ?? "") 为本船" + (t.dims != nil ? "，尺寸来自其 AIS 静态报告，请核对" : "")
        ownCandidate = nil
    }
    func dismissOwnCandidate() { ownCandidate = nil }

    /// 实船有效尺寸：未收到 AIS/档案且未手填时在实船模式下返回 `nil`（防止拿 190m 演示值假算靠泊）。
    var ownDims: ShipDimensions? { profile.effectiveDims }
    var currentOwnMMSI: Int? { (ownStaticInfo?.mmsi.nilIfZero) ?? store.ownMMSI }
    /// 查找指定 MMSI 的 AIS 目标（供 STS 并靠生成虚拟泊位线）。
    func target(mmsi: Int) -> AISTarget? { store.targets[mmsi] }
    /// STS 动态泊位线：目标 AIS 位置 ≤ 30 s、有真艏向（或 SOG ≥ 2 kn 的 COG）才给线；否则返回原因，调用方不得悄悄回退到别的泊位线（审核 S1-4）。
    func stsLine(mmsi: Int, ownLat: Double, ownLon: Double) -> BerthLine.STSResult {
        guard let tg = store.targets[mmsi] else { return .issue(.targetMissing) }
        return BerthLine.sts(target: tg, ownLat: ownLat, ownLon: ownLon, now: now)
    }
    /// 从 AIS 缓存获取（含未进目标列表的辅助查询）。
    var isNonRealTimeReplay: Bool { replaying && abs(replaySpeed - 1.0) > 0.05 }
}

private extension Int {
    var nilIfZero: Int? { self == 0 ? nil : self }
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
