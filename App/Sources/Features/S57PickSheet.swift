import SwiftUI
import NaviCore
import S57Kit

/// 海图点击拾取 S-57 物标属性卡，支持从 `SLCONS` / `BERTHS` 一键共线简化提取泊位线。
struct S57PickSheet: View {
    let features: [PickedS57Feature]
    let berthStore: BerthStore
    let ownPosition: GeoPoint?
    @Environment(\.dismiss) private var dismiss
    @State private var note: String?
    @State private var noteIsError = false

    var body: some View {
        NavigationStack {
            List {
                if let note {
                    Text(note).font(.caption).foregroundStyle(noteIsError ? Color.orange : Color.green)
                }
                ForEach(features) { f in
                    Section(f.chineseTitle) {
                        if f.canExtractBerth {
                            Button {
                                extractBerth(f)
                            } label: {
                                Label("提取为泊位线（自动 2.5 m 共线简化）", systemImage: "ruler")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(ownPosition == nil)
                            if ownPosition == nil {
                                Text("没有本船位置，无法确定水域在码头哪一侧：请先接入数据源（或演示船）再提取。")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            Text("提取的线段取自当前屏幕图块，可能在图块边界被截断；提取后请在海图上核对两端。")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        if f.attributes.isEmpty {
                            Text("无附加属性").font(.caption).foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(f.attributes.enumerated()), id: \.offset) { _, kv in
                                LabeledContent(kv.key, value: kv.value)
                                    .font(.caption.monospacedDigit())
                            }
                        }
                    }
                }
            }
            .navigationTitle("物标详情（\(features.count)）")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func extractBerth(_ f: PickedS57Feature) {
        let s57Coords = f.coordinates.map { Coord(lon: $0.lon, lat: $0.lat) }
        let simplified = S57BerthExtractor.simplifyCollinear(s57Coords, toleranceMeters: 2.5)
        let pts = simplified.map { GeoPoint(lat: $0.lat, lon: $0.lon) }
        // 水域侧由本船所在一侧决定；没有本船位置时宁可拒绝，也不拿线上某点充数（审核 S1-6）
        guard let water = ownPosition else {
            note = "没有本船位置，无法确定水域侧，未提取。"; noteIsError = true; return
        }
        guard let line = BerthLine.make(name: "S57·\(f.acronym)", kind: .side, points: pts, waterPoint: water) else {
            note = "几何无效，未提取。"; noteIsError = true; return
        }
        berthStore.add(line)
        noteIsError = false
        let active = berthStore.activeID == line.id
        note = "已提取「\(line.name)」（\(pts.count) 点，水域侧取本船所在一侧）" + (active ? "，并已设为主泊位线。" : "；当前主泊位线未变，可在泊位列表中改选。")
    }
}
