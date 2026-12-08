import SwiftUI
import UniformTypeIdentifiers
import NaviCore

/// 「日志与回放」：录制开关、已录日志列表（导入 / 回放 / 导出 / 重命名 / 删除）与回放控制。
/// 对标 CaptMate 的「Record data」+「Logs and replay」：回放期间实时源暂停、结束后自动恢复。
struct LogsReplayView: View {
    let model: ConnectionModel
    @Environment(\.dismiss) private var dismiss

    @State private var showImporter = false
    @State private var pendingExport: LogSession?
    @State private var shareItem: ShareBundle?
    @State private var renaming: LogSession?
    @State private var renameText = ""
    @State private var deleting: LogSession?
    @State private var dragFraction: Double?

    private var recorder: LogRecorder { model.recorder }
    private var library: LogLibrary { model.library }

    var body: some View {
        NavigationStack {
            List {
                recordSection
                if model.replaying { replaySection }
                logsSection
            }
            .navigationTitle("日志与回放")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .onAppear { library.reload() }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .text, .data], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { for u in urls { library.importFile(u) } }
            }
            .sheet(item: $shareItem) { b in
                ShareLink("导出记录文件", items: b.urls).padding()
            }
            .alert("记录文件含敏感船舶位置与 MMSI", isPresented: Binding(get: { pendingExport != nil }, set: { if !$0 { pendingExport = nil } })) {
                Button("确认导出") { if let s = pendingExport { shareItem = ShareBundle(urls: s.files) }; pendingExport = nil }
                Button("取消", role: .cancel) { pendingExport = nil }
            } message: {
                Text("NMEA 原始记录包含本船及周边船舶 MMSI、经纬度轨迹。请确认仅用于合法复盘或脱敏分析。")
            }
            .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("名称", text: $renameText)
                Button("取消", role: .cancel) { renaming = nil }
                Button("确定") { if let s = renaming { library.rename(s, to: renameText) }; renaming = nil }
            }
            .confirmationDialog("永久删除这条日志？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("永久删除（无法恢复）", role: .destructive) { if let s = deleting { library.delete(s) }; deleting = nil }
                Button("取消", role: .cancel) { deleting = nil }
            } message: {
                if let s = deleting { Text("「\(s.title)」\(s.partCount > 1 ? "共 \(s.partCount) 卷" : "")将被删除。") }
            }
        }
    }

    // MARK: 录制

    private var recordSection: some View {
        Section {
            Toggle(isOn: Binding(get: { recorder.enabled }, set: { recorder.enabled = $0 })) {
                Label("录制数据", systemImage: "record.circle").foregroundStyle(recorder.isWriting ? Color.red : Color.primary)
            }
            if let err = recorder.lastError {
                HStack(alignment: .top) {
                    Label(err, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
                    Spacer()
                    Button("知道了") { recorder.lastError = nil }.buttonStyle(.bordered).controlSize(.mini)
                }
            }
            if recorder.isWriting, let name = recorder.fileName {
                VStack(alignment: .leading, spacing: 2) {
                    Text("● 正在写入 \(name)").font(.footnote.monospaced()).foregroundStyle(.red)
                    Text("\(sizeText(Int64(recorder.bytes)))｜\(recorder.lines) 行").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } else if recorder.enabled {
                Text(model.replaying ? "回放期间暂停录制，回放停止后自动续录（新文件）。"
                                     : "已开启：收到第一行数据即开始写文件。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("录制")
        } footer: {
            Text("每行原样保存（含校验和错误的语句）。单文件满 20 MB 自动分卷，自动录制的文件保留 30 天。开关独立于连接：断线、切换数据源、后台重连后自动续写。")
        }
    }

    // MARK: 回放控制

    @ViewBuilder private var replaySection: some View {
        Section("回放控制") {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.replayTitle).font(.footnote.monospaced()).lineLimit(1)
                if model.replayLoading {
                    HStack { ProgressView(); Text("正在读取并解析日志…").font(.caption).foregroundStyle(.secondary) }
                } else {
                    HStack {
                        if let u = model.replayUTC { Text(Self.clock(u)).font(.callout.monospacedDigit().weight(.semibold)) }
                        Spacer()
                        Text("\(Self.duration(model.replayElapsed)) / \(Self.duration(model.replayTotal))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            if !model.replayLoading {
                Slider(value: Binding(get: { dragFraction ?? model.replayProgressFraction }, set: { dragFraction = $0 }), in: 0...1) { editing in
                    // 只在松手时 seek：拖动过程中不反复清管线
                    if !editing, let f = dragFraction { model.seekReplay(fraction: f); dragFraction = nil }
                }
                HStack {
                    if model.replayEnded {
                        Button { model.restartReplay() } label: { Label("重播", systemImage: "arrow.counterclockwise") }.buttonStyle(.bordered)
                    } else {
                        Button { model.toggleReplayPause() } label: {
                            Label(model.replayPaused ? "继续" : "暂停", systemImage: model.replayPaused ? "play.fill" : "pause.fill")
                        }.buttonStyle(.bordered)
                    }
                    Spacer()
                    Button(role: .destructive) { model.stopReplay() } label: { Label("停止并恢复实时源", systemImage: "stop.fill") }
                        .buttonStyle(.borderedProminent)
                }
                Picker("倍速", selection: Binding(get: { model.replaySpeed }, set: { model.setReplaySpeed($0) })) {
                    ForEach(Self.speeds, id: \.self) { Text(Self.speedText($0)).tag($0) }
                }.pickerStyle(.segmented)
                Toggle("循环播放", isOn: Binding(get: { model.replayLoop }, set: { model.replayLoop = $0 }))
                if model.isNonRealTimeReplay {
                    Text("非 1× 倍速：靠泊 ROT 提示音已静音；结算按日志时钟推进，与 1× 结果一致。").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: 日志列表

    private var logsSection: some View {
        Section {
            Button { showImporter = true } label: { Label("导入日志或 NMEA 文本…", systemImage: "square.and.arrow.down") }
            if let m = library.message { Text(m).font(.caption).foregroundStyle(.orange) }
            if library.sessions.isEmpty {
                Text("暂无日志：打开上方「录制数据」开始录制，或导入已有的 .nmealog / .log / .nmea / .txt。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(library.sessions) { s in
                row(s)
            }
        } header: {
            Text("日志（\(library.sessions.count)）")
        } footer: {
            Text("回放时实时数据源与录制会暂停，停止后自动恢复。纯 NMEA 文本没有时间戳，按每秒一帧定位语句（GGA / RMC / GLL）推进。")
        }
    }

    private func isBeingWritten(_ s: LogSession) -> Bool {
        guard recorder.isWriting, let f = recorder.fileName, let p = RecordingFileName.parse(f) else { return false }
        return s.isNative && p.base == s.title
    }

    @ViewBuilder private func row(_ s: LogSession) -> some View {
        let writing = isBeingWritten(s)
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(s.title).font(.footnote.monospaced().weight(.semibold)).lineLimit(1)
                    if writing { Text("录制中").font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 1).background(Color.red.opacity(0.2), in: Capsule()).foregroundStyle(.red) }
                    if s.isImported { Text("导入").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1).background(Color.secondary.opacity(0.2), in: Capsule()) }
                }
                Text(subtitle(s)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Menu {
                ForEach(Self.speeds, id: \.self) { sp in
                    Button("\(Self.speedText(sp)) 回放") { model.startReplay(s, speed: sp); dismiss() }
                }
            } label: { Label("回放", systemImage: "play.circle") }
                .buttonStyle(.bordered).controlSize(.small).disabled(writing)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { deleting = s } label: { Label("删除", systemImage: "trash") }.disabled(writing)
            Button { pendingExport = s } label: { Label("导出", systemImage: "square.and.arrow.up") }.tint(.blue)
        }
        .contextMenu {
            Button { renameText = s.title; renaming = s } label: { Label("重命名", systemImage: "pencil") }.disabled(writing)
            Button { pendingExport = s } label: { Label("导出…", systemImage: "square.and.arrow.up") }
            Button(role: .destructive) { deleting = s } label: { Label("删除…", systemImage: "trash") }.disabled(writing)
        }
    }

    private func subtitle(_ s: LogSession) -> String {
        var parts: [String] = []
        if let d = s.summary?.firstUTC { parts.append(Self.utcStamp(d)) }
        if let dur = s.summary?.durationSeconds { parts.append(Self.duration(dur)) }
        else if s.summary?.format == .plainNMEA { parts.append("无时间戳") }
        parts.append(sizeText(s.bytes))
        if s.partCount > 1 { parts.append("\(s.partCount) 卷") }
        return parts.joined(separator: "｜")
    }

    // MARK: 格式化

    static let speeds: [Double] = [0.5, 1, 2, 4, 10]
    static func speedText(_ v: Double) -> String { String(format: "%g×", v) }

    private func sizeText(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    static func duration(_ sec: Double) -> String {
        let t = Int(max(0, sec.rounded()))
        return String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }

    /// `2026-12-08T08:12:30.123Z` → `08:12:30Z`
    static func clock(_ iso: String) -> String {
        guard let t = iso.split(separator: "T").last else { return iso }
        return String(t.prefix(8)) + "Z"
    }

    static func utcStamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm'Z'"
        return f.string(from: d)
    }
}

struct ShareBundle: Identifiable {
    let id = UUID()
    let urls: [URL]
}
