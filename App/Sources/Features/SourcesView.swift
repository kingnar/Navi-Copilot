import SwiftUI
import NaviCore

struct SourcesView: View {
    @Bindable var model: ConnectionModel
    @AppStorage("allowActiveAISQuery") private var allowQuery = true
    @State private var showQuickSheet = false
    @State private var shareLogURL: URL?
    @State private var pendingExportURL: URL?

    var body: some View {
        NavigationStack {
            List {
                Section("连接") {
                    Button {
                        model.autoScanPlugs(autoConnectBest: true)
                    } label: {
                        HStack {
                            Label(model.scanning ? "正在扫描局域网引航插头…" : "一键自动扫描并连接插头", systemImage: "dot.radiowaves.left.and.right")
                            Spacer()
                            if model.scanning { ProgressView() }
                        }
                    }.disabled(model.scanning)

                    if let msg = model.scanMessage {
                        Text(msg).font(.caption).foregroundStyle(model.discoveredPlugs.isEmpty ? .orange : .secondary)
                    }
                    ForEach(model.discoveredPlugs) { plug in
                        Button {
                            model.connect(to: plug)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(plug.name)（\(plug.transport.rawValue.uppercased()) \(plug.host ?? "*"):\(plug.port)）")
                                    .font(.callout)
                                Text(plug.capabilities.map(\.rawValue).sorted().joined(separator: " · "))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }

                    Menu("设备预设（\(DevicePresets.all.count) 款）") {
                        ForEach(DevicePresets.recommended(forLocalIPv4: DevicePresets.localWiFiIPv4())) { p in
                            Button("\(p.name)（\(p.transport.rawValue.uppercased())）") { model.applyPreset(p) }
                        }
                    }
                    Picker("协议", selection: $model.transportKind) {
                        ForEach(TransportKindSelection.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                    if model.transportKind == .ble {
                        Button {
                            model.startBLEScan()
                        } label: {
                            HStack {
                                Label(model.bleScanning ? "正在扫描 BLE 蓝牙插头…" : "扫描低功耗蓝牙引航插头 (0xFFE1/NUS)", systemImage: "wave.3.right")
                                Spacer()
                                if model.bleScanning { ProgressView() }
                            }
                        }
                        if let msg = model.bleMessage { Text(msg).font(.caption).foregroundStyle(.secondary) }
                        ForEach(model.blePlugs) { bp in
                            Button {
                                model.connectBLE(bp)
                            } label: {
                                HStack {
                                    Text(bp.name)
                                    Spacer()
                                    Text("\(bp.rssi) dBm").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        HStack {
                            TextField("地址", text: $model.host).disabled(model.useUDP).textInputAutocapitalization(.never).autocorrectionDisabled()
                            TextField("端口", text: $model.port).keyboardType(.numberPad).frame(width: 80)
                        }
                    }
                    HStack {
                        Button("连接") { model.connect() }.buttonStyle(.bordered)
                        Button("演示船") { model.startDemo() }.buttonStyle(.bordered)
                        Button("演示 +200 船") { model.startDemo(targets: 200) }.buttonStyle(.bordered)
                        Button("断开") { model.disconnect() }.buttonStyle(.bordered)
                    }
                    Toggle("建连自动发送 AIS 静态查询（$ECAIQ）", isOn: $allowQuery)
                    LabeledContent("状态", value: statusText)
                    if model.link == .localNetworkDenied {
                        Text("本地网络权限被拒绝：请到 设置 → 隐私与安全性 → 本地网络，打开本 App。")
                            .font(.footnote).foregroundStyle(.red)
                    }
                    Text("连接引航插头的 WiFi 期间，WiFi 版 iPad 没有互联网，在线底图不可用。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("辅助第二路数据源（Extra，PPU/GNSS 分离接入）") {
                    Toggle("启用辅助数据源", isOn: $model.extraEnabled)
                    if model.extraEnabled {
                        Picker("辅助协议", selection: $model.extraUseUDP) {
                            Text("TCP").tag(false); Text("UDP").tag(true)
                        }.pickerStyle(.segmented)
                        HStack {
                            TextField("辅助地址", text: $model.extraHost).disabled(model.extraUseUDP).textInputAutocapitalization(.never).autocorrectionDisabled()
                            TextField("端口", text: $model.extraPort).keyboardType(.numberPad).frame(width: 80)
                        }
                        HStack {
                            Button("连接辅助源") { model.connectExtra() }.buttonStyle(.bordered)
                            Button("断开辅助源") { model.disconnectExtra() }.buttonStyle(.bordered)
                            Spacer()
                            Text(model.extraLink == .connected ? "已连接" : (model.extraLink == .connecting ? "连接中" : "未连接"))
                                .font(.caption).foregroundStyle(model.extraLink == .connected ? .green : .secondary)
                        }
                    }
                }
                Section("回放") {
                    if model.replayFiles.isEmpty { Text("暂无记录文件").foregroundStyle(.secondary) }
                    ForEach(model.replayFiles, id: \.self) { url in
                        HStack {
                            Text(url.lastPathComponent).font(.footnote.monospaced()).lineLimit(1)
                            Spacer()
                            Button("1×") { model.startReplay(url, speed: 1) }.buttonStyle(.bordered)
                            Button("4×") { model.startReplay(url, speed: 4) }.buttonStyle(.bordered)
                            Button("导出") { pendingExportURL = url }.buttonStyle(.bordered)
                        }
                    }
                    if model.replaying {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("回放中 \(model.replayProgress)（\(Int(model.replaySpeed))×）").font(.footnote.monospacedDigit())
                                Spacer()
                                Button(model.replayPaused ? "继续" : "暂停") { model.toggleReplayPause() }.buttonStyle(.bordered).controlSize(.mini)
                                ForEach([1.0, 2.0, 4.0, 10.0], id: \.self) { spd in
                                    Button("\(Int(spd))×") { model.setReplaySpeed(spd) }
                                        .buttonStyle(.bordered).controlSize(.mini)
                                }
                            }
                            Slider(value: Binding(get: { model.replayProgressFraction }, set: { model.seekReplay(fraction: $0) }), in: 0...1)
                        }
                    }
                    Button("刷新记录列表") { model.refreshReplayFiles() }
                }
                Section("本船（融合）") { ReadoutView(snap: model.snapshot) }
                TerminalHealthSection(model: model)
                Section("记录") {
                    Toggle("记录原始语句", isOn: Binding(get: { model.recording },
                        set: { $0 ? model.startRecording() : model.stopRecording() }))
                    if let p = model.recordingPath { Text(p).font(.footnote.monospaced()) }
                }
                Section("原始语句（有效 \(model.okCount) ｜ 错误 \(model.badCount)）") {
                    Button("清空", role: .destructive) { model.clear() }
                    ForEach(model.rawLines.suffix(80).reversed()) { l in
                        Text(l.text).font(.caption.monospaced())
                            .foregroundStyle(l.valid ? Color.primary : Color.red)
                            .lineLimit(2)
                    }
                }
            }
            .navigationTitle("数据源")
            .sheet(isPresented: $showQuickSheet) { OwnShipQuickSheet(model: model) }
            .sheet(item: Binding(get: { shareLogURL.map { ShareableURL(url: $0) } }, set: { if $0 == nil { shareLogURL = nil } })) { s in
                ShareLink("导出记录文件", item: s.url).padding()
            }
            .alert("记录文件含敏感船舶位置与 MMSI", isPresented: Binding(get: { pendingExportURL != nil }, set: { if !$0 { pendingExportURL = nil } })) {
                Button("确认导出") { shareLogURL = pendingExportURL; pendingExportURL = nil }
                Button("取消", role: .cancel) { pendingExportURL = nil }
            } message: {
                Text("NMEA 原始记录包含本船及周边船舶 MMSI、经纬度轨迹。请确认仅用于合法复盘或脱敏分析。")
            }
        }
    }

    private var statusText: String {
        switch model.link {
        case .idle: "未连接"
        case .connecting: "连接中…"
        case .connected: "已连接"
        case .silent(let s): "已连接但 \(s) s 无数据"
        case .disconnected(let r): "已断开：\(r)"
        case .localNetworkDenied: "本地网络权限被拒"
        }
    }
}

private struct ReadoutView: View {
    let snap: OwnShipSnapshot

    var body: some View {
        row("位置", snap.position.map { String(format: "%.5f°, %.5f°", $0.value.latitude, $0.value.longitude) }, snap.position)
        row("SOG / COG", snap.velocity.map {
            "\($0.value.sogKnots.map { String(format: "%.2f kn", $0) } ?? "—") / \($0.value.cogTrue.map { String(format: "%.1f°", $0) } ?? "—")"
        }, snap.velocity)
        row("艏向", snap.heading.map { String(format: "%.1f°", $0.value) }, snap.heading)
        if let mhdg = snap.latestMagneticHeading {
            LabeledContent("磁航向参考（HDM，不入融合）") { Text(String(format: "%.1f°M", mhdg)).monospacedDigit().foregroundStyle(.secondary) }
        }
        if snap.clockSkewWarning, let skew = snap.clockSkewSeconds {
            Text(String(format: "⚠︎ 设备时钟与 UTC 偏差 %.0f s，已停用 VDO 秒戳扣减", skew)).font(.caption).foregroundStyle(.orange)
        }
        row("ROT", snap.rot.map { r in
            switch r.value {
            case .degPerMin(let v): String(format: "%+.1f °/min", v) + (snap.rotSigmaDegPerMin.map { String(format: "（±%.1f）", $0) } ?? "")
            case .fastTurn(let right): right ? "快速右转（无定量）" : "快速左转（无定量）"
            }
        }, snap.rot)
    }

    private func row<V: Sendable & Equatable>(_ title: String, _ text: String?, _ r: Reading<V>?) -> some View {
        LabeledContent(title) {
            if let text, let r {
                VStack(alignment: .trailing) {
                    Text(text).monospacedDigit().foregroundStyle(r.fresh ? Color.primary : Color.secondary)
                    Text("\(originName(r.origin)) · \(Int(r.ageSeconds)) s\(r.fresh ? "" : " · 过期")")
                        .font(.caption2).foregroundStyle(r.fresh ? Color.secondary : Color.orange)
                }
            } else { Text("—").foregroundStyle(.secondary) }
        }
    }

    private func originName(_ o: Origin) -> String {
        switch o { case .gnss: "GNSS"; case .ownAIS: "VDO"; case .nmeaHeading: "HDT"; case .terminalROT: "终端 ROT" }
    }
}

private struct ShareableURL: Identifiable {
    let id = UUID()
    let url: URL
}

/// 引航终端：健康面板、源间校验、ROT 零偏校核、本船识别。
private struct TerminalHealthSection: View {
    let model: ConnectionModel
    var body: some View {
        Section("终端健康") {
            if model.healthRows.isEmpty { Text("暂无语句").foregroundStyle(.secondary) }
            ForEach(model.healthRows) { r in
                HStack {
                    Text(r.key).font(.callout.monospaced())
                    Spacer()
                    Text(r.rateHz.map { String(format: "%.1f Hz", $0) } ?? "—").monospacedDigit()
                    Text("\(r.count) 条｜\(Int(r.ageSeconds)) s 前").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            HStack {
                Text("校验和错误（5 min）")
                Spacer()
                Text("\(model.checksumCounts.bad) / \(model.checksumCounts.total)").monospacedDigit()
                    .foregroundStyle(model.checksumAlarm ? .red : .secondary)
            }
            if model.checksumAlarm { Text("校验和错误激增（≥10 条且 ≥5%）：检查线缆 / 信号质量").font(.caption).foregroundStyle(.red) }
            ForEach(model.proprietaryHints, id: \.self) { Text("专有语句 \($0)").font(.caption).foregroundStyle(.secondary) }
            ForEach(Array(model.crossIssues.enumerated()), id: \.offset) { _, i in
                switch i {
                case .positionMismatch(let m): Text(String(format: "位置源相差 %.0f m（GNSS ↔ VDO），请核对天线 / 数据源", m)).font(.caption).foregroundStyle(.red)
                case .headingMismatch(let d):
                    Text(String(format: "艏向源相差 %.0f°（陀螺 ↔ VDO）", d) + (d > 30 ? "：疑似航向偏置未设" : "")).font(.caption).foregroundStyle(.red)
                }
            }
            rotBiasRow
            if let c = model.ownCandidate {
                VStack(alignment: .leading, spacing: 6) {
                    Text("疑似本船：\(c.name ?? "MMSI \(c.mmsi)")（0.25 nm 内、航向相近）").font(.callout)
                    HStack {
                        Button("确认为本船") { model.adoptOwnCandidate() }.buttonStyle(.bordered)
                        Button("忽略") { model.dismissOwnCandidate() }.buttonStyle(.bordered)
                    }
                }
            }
            if let n = model.ownMMSINote { Text(n).font(.caption).foregroundStyle(.secondary) }
            OwnDataChecklist(model: model)
        }
    }

    @ViewBuilder private var rotBiasRow: some View {
        switch model.rotBias {
        case .collecting(let why):
            VStack(alignment: .leading, spacing: 2) {
                Text("ROT 零偏校核：未收敛（精度保持「未校核」）").font(.callout)
                ForEach(why, id: \.self) { Text("· \($0)").font(.caption).foregroundStyle(.secondary) }
            }
        case .converged(let b, let ci, let ok):
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "ROT 零偏 %+.2f ± %.2f °/min", b, ci)).font(.callout.monospacedDigit())
                Text(ok ? "在容差内：可挂「终端级」（未经实测标定）" : "超出容差：请到设备页面重新标定 ROT").font(.caption).foregroundStyle(ok ? Color.secondary : Color.red)
            }
        }
    }
}

/// 本船数据获取清单：默认全自动（插头 / 船上 AIS 的动态与静态报告），逐项显示是否真的取到、来自哪里。
private struct OwnDataChecklist: View {
    let model: ConnectionModel
    @AppStorage("ownProfileMode") private var modeRaw = ProfileMode.auto.rawValue

    private enum State { case ok(String), waiting(String), missing(String), manual(String), warn(String) }

    private func line(_ title: String, _ s: State) -> some View {
        let (icon, color, text): (String, Color, String) = switch s {
        case .ok(let t): ("checkmark.circle.fill", .green, t)
        case .waiting(let t): ("clock", .orange, t)
        case .missing(let t): ("xmark.circle", .red, t)
        case .manual(let t): ("pencil.circle", .secondary, t)
        case .warn(let t): ("exclamationmark.triangle.fill", .orange, t)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).font(.caption)
            Text(title).font(.callout)
            Spacer()
            Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }

    private func dynamic<V: Sendable & Equatable>(_ r: Reading<V>?, none: String) -> State {
        guard let r else { return .missing(none) }
        let src: String = switch r.origin { case .gnss: "插头 GNSS"; case .ownAIS: "VDO"; case .nmeaHeading: "HDT"; case .terminalROT: "ROT 语句" }
        return r.fresh ? .ok("自动 · \(src)") : .warn("过期 · \(src) · \(Int(r.ageSeconds)) s")
    }

    private func stat(_ src: ProfileSource, _ value: String, hasLive: Bool) -> State {
        switch src {
        case .ais: return .ok("自动 · AIS · \(value)")
        case .cached: return .warn("MMSI 档案 · \(value)（等待本次更新）")
        case .manual: return .manual("手填备选 · \(value)")
        case .default: return model.isLive ? .waiting("等待 AIS 静态（已发查询）· 暂未套用假尺寸") : .waiting("未连接 · 无实船尺寸")
        }
    }

    var body: some View {
        let p = model.profile
        let s = model.snapshot
        let o = model.ownStaticInfo
        let d = p.dims
        Group {
            Text("本船数据获取（默认全自动）").font(.subheadline.bold())
            line("位置", dynamic(s.position, none: "无数据"))
            if let q = s.gnssQuality { line("定位质量", .ok(q)) }
            line("航速 / 航向", dynamic(s.velocity, none: "无数据"))
            line("艏向", dynamic(s.heading, none: "无数据"))
            line("转首率 ROT", dynamic(s.rot, none: "无（靠泊降级为单一横移速度）"))
            line("船名 / MMSI", o.map { .ok("自动 · " + [$0.name, $0.mmsi > 0 ? "MMSI \($0.mmsi)" : nil].compactMap { $0 }.joined(separator: " · ")) }
                 ?? (model.isLive ? .waiting("等待 AIS 静态（已发送 $ECAIQ 查询）") : .missing("未连接")))
            line("船长 × 船宽", p.effectiveDims.map { stat(p.dimsSource, String(format: "%.0f × %.0f m", $0.length, $0.beam), hasLive: o != nil) }
                 ?? .waiting("等待实船尺寸（已安全拦截 190m 演示值）"))
            line("天线位置（距首 / 尾 / 左 / 右）", stat(p.antennaSource, String(format: "%.0f / %.0f / %.0f / %.0f m", d.toBow, d.toStern, d.toPort, d.toStarboard), hasLive: o != nil))
            line("吃水", p.draught.map { stat(p.draughtSource, String(format: "%.1f m", $0), hasLive: o != nil) } ?? .waiting("AIS 未录入吃水，请手填"))
            ForEach(p.issues, id: \.self) { Text("⚠︎ \($0)").font(.caption).foregroundStyle(.orange) }
            Text("TCP 建连自动请求 $ECAIQ,SSD/VSD 并结合 MMSI 档案库秒级恢复尺寸；手填仅作分项备选，不被自动数据覆盖。")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
