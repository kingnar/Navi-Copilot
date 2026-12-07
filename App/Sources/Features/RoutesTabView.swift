import SwiftUI
import Charts
import UniformTypeIdentifiers
import NaviCore

/// 「航线潮汐」页：航线库（导入 GPX/RTZ、激活）+ 潮汐曲线与 UKC 估算。
struct RoutesTabView: View {
    let routes: RouteStore
    let model: ConnectionModel
    let settings: AppSettings
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            List {
                routeSection
                TideSectionView(model: model)
            }
            .navigationTitle("航线与潮汐")
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.xml, .data]) { r in
                if case .success(let u) = r { routes.importFile(u) } else if case .failure(let e) = r { routes.note = e.localizedDescription }
            }
        }
    }

    // MARK: 航线

    @ViewBuilder private var routeSection: some View {
        Section("航线") {
            if routes.routes.isEmpty { Text("暂无航线。可导入 GPX（rte / trk）或 XML 的 RTZ。").foregroundStyle(.secondary) }
            ForEach(routes.routes) { r in
                HStack {
                    Button { routes.activeID = (routes.activeID == r.id ? nil : r.id) } label: {
                        Image(systemName: routes.activeID == r.id ? "checkmark.circle.fill" : "circle")
                    }.buttonStyle(.plain)
                    VStack(alignment: .leading) {
                        Text(r.name)
                        Text(String(format: "%d 点｜%.1f nm", r.points.count, r.totalMeters / 1852)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("删除", role: .destructive) { routes.remove(r.id) }.buttonStyle(.bordered)
                }
            }
            Button("导入 GPX / RTZ…") { showImporter = true }
            Stepper(value: Binding(get: { routes.xteLimitNm }, set: { routes.xteLimitNm = $0 }), in: 0.01...1, step: 0.01) {
                Text(String(format: "XTE 告警限 %.2f nm（≈ %.0f m）", routes.xteLimitNm, routes.xteLimitNm * 1852))
            }
            if let n = routes.note { Text(n).font(.caption).foregroundStyle(.secondary) }
            Text("大圆航段；到点半径 0.05 nm 或越过垂线即切到下一段。XTE 告警仅 SOG ≥ 1 kn 时判定，每 2 min 重复。Wheel-over 线未做。").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct TideLegendSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let rows: [(TideStrength, String)] = [
        (.superSpring, "初二、初三、十六、十七、十八（含八月十九）"),
        (.spring, "初一、初四、十五、十九、廿九、三十"),
        (.moderate, "初五、初六、十一~十四、二十~廿一、廿六~廿八"),
        (.neap, "初七~初十、廿二~廿五"),
    ]
    var body: some View {
        NavigationStack {
            List {
                Section("中国沿海农历潮汛对照") {
                    ForEach(rows, id: \.0.rawValue) { lv, days in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { Text(lv.rawValue).font(.headline); Spacer(); Text("农历 " + days).font(.caption) }
                            Text(lv.hint).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("说明") {
                    Text("按中国沿海潮龄滞后（朔望后 1–3 天达大潮峰值）的经验规则划分，沿用 weather-briefing 项目的判定表，未对照官方资料核验【待核实】。强冷空气减水、台风增水时实际水位会显著偏离天文潮，进出港 UKC 请以纸质《潮汐表》与最新海图为准。").font(.caption)
                }
            }
            .navigationTitle("潮汛对照").toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
