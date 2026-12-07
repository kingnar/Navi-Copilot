import SwiftUI
import NaviCore

struct SourcesView: View {
    @Bindable var model: ConnectionModel

    var body: some View {
        NavigationStack {
            List {
                Section("连接") {
                    Menu("设备预设") {
                        ForEach(DevicePresets.all) { p in
                            Button("\(p.name)（\(p.transport.rawValue.uppercased())）") { model.applyPreset(p) }
                        }
                    }
                    Picker("协议", selection: $model.useUDP) {
                        Text("TCP").tag(false)
                        Text("UDP 单播").tag(true)
                    }.pickerStyle(.segmented)
                    HStack {
                        TextField("地址", text: $model.host).disabled(model.useUDP).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("端口", text: $model.port).keyboardType(.numberPad).frame(width: 80)
                    }
                    HStack {
                        Button("连接") { model.connect() }.buttonStyle(.borderedProminent)
                        Button("演示船") { model.startDemo() }.buttonStyle(.bordered)
                        Button("演示 +200 船") { model.startDemo(targets: 200) }.buttonStyle(.bordered)
                        Button("断开") { model.disconnect() }.buttonStyle(.bordered)
                    }
                    LabeledContent("状态", value: statusText)
                    if model.link == .localNetworkDenied {
                        Text("本地网络权限被拒绝：请到 设置 → 隐私与安全性 → 本地网络，打开本 App。")
                            .font(.footnote).foregroundStyle(.red)
                    }
                    Text("连接引航插头的 WiFi 期间，WiFi 版 iPad 没有互联网，在线底图不可用。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("回放") {
                    if model.replayFiles.isEmpty { Text("暂无记录文件").foregroundStyle(.secondary) }
                    ForEach(model.replayFiles, id: \.self) { url in
                        HStack {
                            Text(url.lastPathComponent).font(.footnote.monospaced()).lineLimit(1)
                            Spacer()
                            Button("1×") { model.startReplay(url, speed: 1) }.buttonStyle(.bordered)
                            Button("4×") { model.startReplay(url, speed: 4) }.buttonStyle(.bordered)
                        }
                    }
                    if model.replaying { Text("回放中 \(model.replayProgress)").font(.footnote) }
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
                        Button("确认为本船") { model.adoptOwnCandidate() }.buttonStyle(.borderedProminent)
                        Button("忽略") { model.dismissOwnCandidate() }.buttonStyle(.bordered)
                    }
                }
            }
            if let n = model.ownMMSINote { Text(n).font(.caption).foregroundStyle(.secondary) }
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
