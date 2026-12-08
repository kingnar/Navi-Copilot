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

    var body: some View {
        NavigationStack {
            List {
                if let note {
                    Text(note).font(.caption).foregroundStyle(.green)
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
        let water = ownPosition ?? pts.first ?? GeoPoint(lat: 0, lon: 0)
        if let line = BerthLine.make(name: "S57·\(f.acronym)", kind: .side, points: pts, waterPoint: water) {
            berthStore.add(line)
            note = "已提取「\(line.name)」并设为主泊位线（\(pts.count) 点）"
        }
    }
}
