import SwiftUI
import NaviCore

/// 泊位库管理：新建（地图点选 / 坐标输入）、选择、翻转水域侧、改名、删除、导出 GPX。
struct BerthView: View {
    let store: BerthStore
    let controller: MapController
    let startDraw: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var coordText = ""
    @State private var coordKind = BerthLineKind.side
    @State private var coordError: String?
    @State private var exportURL: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("泊位线请在岸上联网、用影像核对后保存；影像存在配准误差，手绘泊位线须用已知点或靠妥后的实测距离校核。水域侧在建线时按本船所在一侧固定，可手动翻转。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let n = store.note { Text(n).font(.footnote).foregroundStyle(.red) }
                }
                Section("泊位线") {
                    if store.lines.isEmpty { Text("暂无").foregroundStyle(.secondary) }
                    ForEach(store.lines) { l in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Button { store.activeID = (store.activeID == l.id ? nil : l.id) } label: {
                                    Image(systemName: store.activeID == l.id ? "checkmark.circle.fill" : "circle")
                                }.buttonStyle(.plain)
                                TextField("名称", text: Binding(get: { l.name }, set: { store.rename(l.id, $0) }))
                                Text(l.kind == .side ? "SIDE" : "END").font(.caption2).padding(3).background(.thinMaterial, in: Capsule())
                            }
                            HStack {
                                Text("\(l.points.count) 点｜水域在前进方向\(l.waterSide > 0 ? "左" : "右")侧").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("翻转水域侧") { store.flip(l.id) }.buttonStyle(.bordered)
                                Button("删除", role: .destructive) { store.remove(l.id) }.buttonStyle(.bordered)
                            }
                        }
                    }
                }
                .disabled(store.readOnly)
                Section("新建") {
                    Picker("类型", selection: $coordKind) { Text("SIDE 沿舷").tag(BerthLineKind.side); Text("END 艏艉限制").tag(BerthLineKind.end) }
                        .pickerStyle(.segmented)
                    Button("在地图上点选…") { store.drawKind = coordKind; dismiss(); startDraw() }
                    TextEditor(text: $coordText).frame(minHeight: 90).font(.callout.monospaced())
                        .overlay(alignment: .topLeading) { if coordText.isEmpty { Text("每行一点：纬度,经度（十进制度，WGS-84）").font(.caption).foregroundStyle(.secondary).padding(8).allowsHitTesting(false) } }
                    Button("用坐标创建") { createFromText() }.disabled(coordText.isEmpty)
                    if let e = coordError { Text(e).font(.caption).foregroundStyle(.red) }
                }
                .disabled(store.readOnly)
                Section {
                    if let u = exportURL { ShareLink("导出 GPX", item: u) }
                    else { Button("生成 GPX 导出文件") { exportURL = writeGPX() } }
                }
            }
            .navigationTitle("泊位线")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func createFromText() {
        var pts: [GeoPoint] = []
        for (i, raw) in coordText.split(whereSeparator: \.isNewline).enumerated() {
            let p = raw.split(whereSeparator: { ",，;；、 \t\u{00A0}\u{3000}".contains($0) }).compactMap { Double($0) }
            guard p.count == 2, abs(p[0]) <= 90, abs(p[1]) <= 180 else { coordError = "第 \(i + 1) 行不是有效的「纬度,经度」"; return }
            pts.append(GeoPoint(lat: p[0], lon: p[1]))
        }
        guard pts.count >= 2 else { coordError = "至少需要两行坐标"; return }
        let c = controller.centerAndZoom
        let water = controller.ownPosition ?? c.map { GeoPoint(lat: $0.lat, lon: $0.lon) } ?? pts[0]
        store.draft = pts
        store.drawKind = coordKind
        store.finishDrawing(kind: coordKind, waterPoint: water)
        coordText = ""; coordError = store.note
    }

    private func writeGPX() -> URL? {
        let u = FileManager.default.temporaryDirectory.appending(path: "berths.gpx")
        try? store.gpx().write(to: u, atomically: true, encoding: .utf8)
        return u
    }
}
