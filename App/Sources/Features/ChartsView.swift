import SwiftUI
import UniformTypeIdentifiers

/// S-57 电子海图管理：导入 .000 / NOAA ENC ZIP、启停、安全水深、删除。
struct ChartsView: View {
    let store: ChartStore
    let controller: MapController
    @State private var showImporter = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("S-57 为简化的 S-52 风格显示，不是认证 ECDIS 显示；仅作辅助参考。v1 只读基础图幅（.000），ZIP 内的 .001+ 更新文件不会应用，该图幅会标「未更新」，且不得用于净空计算。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("安全水深") {
                    Stepper(value: Binding(get: { store.safetyDepth }, set: { store.safetyDepth = $0 }), in: 1...50, step: 1) {
                        Text("安全水深 \(Int(store.safetyDepth)) m")
                    }
                    if let c = store.safetyContour { Text("安全等深线取现有最小 ≥ 设定值：\(String(format: "%g", c)) m").font(.caption).foregroundStyle(.secondary) }
                    else { Text("当前图幅没有 DEPCNT 等深线").font(.caption).foregroundStyle(.secondary) }
                }
                Section("显示类别（S-52）") {
                    Picker("显示类别", selection: Binding(get: { store.displayCategory }, set: { store.displayCategory = $0 })) {
                        Text("基本").tag(0); Text("标准").tag(1); Text("全部").tag(2)
                    }.pickerStyle(.segmented)
                    Toggle("显示全部文字（关闭＝仅重要文字）", isOn: Binding(get: { store.showAllText }, set: { store.showAllText = $0 }))
                    Text("只影响按查找表绘制的要素；手写图层（水深面、陆地、等深线等）不受影响。").font(.caption).foregroundStyle(.secondary)
                }
                Section("航海员选项（S-52）") {
                    Toggle("简化点符号（默认纸海图符号）", isOn: Binding(get: { store.simplifiedSymbols }, set: { store.simplifiedSymbols = $0 }))
                    Toggle("平直边界（默认符号化边界）", isOn: Binding(get: { store.plainBoundaries }, set: { store.plainBoundaries = $0 }))
                    Toggle("浅水图案（DIAMOND1）", isOn: Binding(get: { store.shallowPattern }, set: { store.shallowPattern = $0 }))
                    Toggle("等深线数值标注", isOn: Binding(get: { store.contourLabels }, set: { store.contourLabels = $0 }))
                    Toggle("数据质量区（CATZOC）", isOn: Binding(get: { store.showQuality }, set: { store.showQuality = $0 }))
                    Picker("符号与线宽尺寸", selection: Binding(get: { store.sizePreset }, set: { store.sizePreset = $0 })) {
                        ForEach(S52Symbols.SizePreset.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                    Text("实物尺寸按 0.32 mm / 像素、1 pt ≈ 1/160 英寸近似换算，手机屏上会偏大；文字大小暂不随档位变化。").font(.caption).foregroundStyle(.secondary)
                }
                Section("水深着色（S-52）") {
                    Toggle("四色水深（默认两色）", isOn: Binding(get: { store.fourShades }, set: { store.fourShades = $0 }))
                    if store.fourShades {
                        Stepper(value: Binding(get: { store.shallowContour }, set: { store.shallowContour = $0 }), in: 1...50, step: 1) {
                            Text("浅水等深线 \(Int(store.shallowContour)) m")
                        }
                        Stepper(value: Binding(get: { store.deepContour }, set: { store.deepContour = $0 }), in: 2...200, step: 1) {
                            Text("深水等深线 \(Int(store.deepContour)) m")
                        }
                    }
                    Text("着色与安全等深线都以安全水深为界；等深线上的粗线取数据里现有的最小 ≥ 设定值的等深线。").font(.caption).foregroundStyle(.secondary)
                }
                Section("已导入图幅") {
                    if store.charts.isEmpty { Text("尚未导入").foregroundStyle(.secondary) }
                    ForEach(store.charts) { c in row(c) }
                    Button(store.busy ? "解析中…" : "导入 S-57 图幅（.000 / ZIP）…") { showImporter = true }.disabled(store.busy || store.readOnly)
                    if let n = store.note { Text(n).font(.caption).foregroundStyle(isError(n) ? Color.red : Color.secondary) }
                }
            }
            .navigationTitle("电子海图 S-57")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data]) { r in
                switch r {
                case .success(let u): Task { await store.importFile(u) }
                case .failure(let e): store.note = e.localizedDescription
                }
            }
        }
    }

    private func isError(_ n: String) -> Bool { n.contains("拒绝") || n.contains("不是") || n.contains("没有") }

    private func row(_ c: ChartInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { c.enabled }, set: { store.setEnabled(c.id, $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.id).font(.body.monospaced())
                    Text("用途 \(c.intendedUsage)｜1:\(c.compilationScale)｜版 \(c.edition).\(c.update)｜\(c.issueDate)｜\(c.featureCount) 要素").font(.caption).foregroundStyle(.secondary)
                    Text("测深基准 SDAT \(c.soundingDatum)｜垂直基准 VDAT \(c.verticalDatum)").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if c.hasUnappliedUpdates {
                Label("未更新：\(c.unappliedCount) 个 .001+ 更新文件未应用\(c.updateNote.map { "（\($0)）" } ?? "")。当前 EDTN \(c.edition) UPDN \(c.update) ISDT \(c.issueDate)；禁止用于净空计算。", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let n = c.note { Text(n).font(.caption).foregroundStyle(.orange) }
            HStack {
                Button("定位") { controller.fit(bbox: c.bbox); dismiss() }.buttonStyle(.bordered)
                Button("删除", role: .destructive) { store.remove(c.id) }.buttonStyle(.bordered)
            }
        }
    }
}
