import SwiftUI
import Charts
import UniformTypeIdentifiers
import NaviCore

/// 「航线潮汐」页：航线库（导入 GPX/RTZ、激活）+ 潮汐曲线与 UKC 估算。
struct RoutesTabView: View {
    let routes: RouteStore
    let model: ConnectionModel
    let settings: AppSettings
    let track: TrackLog
    var activeChartDatumNote: (id: String, sdat: Int, hasUnappliedUpdates: Bool)? = nil
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            List {
                routeSection
                TideSectionView(model: model, activeChartDatumNote: activeChartDatumNote)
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
            Text("大圆航段；到点半径取下方「到达圈」或越过垂线即切到下一段。XTE 告警仅 SOG ≥ 1 kn 时判定，每 2 min 重复。已支持 Wheel-Over Line（转向角 ≥ 15°）。").font(.caption).foregroundStyle(.secondary)
        }
        if let r = routes.active {
            Section("当前航线：\(r.name)") {
                Menu {
                    ForEach(1..<r.points.count, id: \.self) { i in
                        Button("\(i + 1). \(r.points[i].name.isEmpty ? "点 \(i + 1)" : r.points[i].name)") { routes.setNext(i) }
                    }
                } label: {
                    LabeledContent("下一航路点", value: routes.progress.map { $0.nextWaypoint.name.isEmpty ? "点 \($0.leg + 2)" : $0.nextWaypoint.name } ?? "—")
                }
                LabeledContent("目的地航路点", value: r.points.last.map { $0.name.isEmpty ? "点 \(r.points.count)" : $0.name } ?? "—")
                Button { routes.reverseActive() } label: { Label("反转航线（复制为新航线并激活）", systemImage: "arrow.left.arrow.right") }
                Button(role: .destructive) { routes.clearActive() } label: { Label("清除航线（取消激活，不删除）", systemImage: "trash") }
            }
        }
        Section("到达与目标 ETA") {
            Stepper(value: Binding(get: { routes.arrivalNm }, set: { routes.arrivalNm = $0 }), in: 0.01...2, step: 0.01) {
                Text(String(format: "到达圈 %.2f nm（≈ %.0f m）", routes.arrivalNm, routes.arrivalNm * 1852))
            }
            Toggle("终点到达告警（响一声）", isOn: Binding(get: { routes.arrivalAlarmOn }, set: { routes.arrivalAlarmOn = $0 }))
            Stepper(value: Binding(get: { routes.plannedKnots }, set: { routes.plannedKnots = $0 }), in: 1...40, step: 0.5) {
                Text(String(format: "计划航速 %.1f kn（SOG < 1 kn 时估算 ETA / 沿线天气用）", routes.plannedKnots))
            }
            Toggle("设定目标到达时刻", isOn: Binding(get: { routes.targetETA != nil }, set: { routes.targetETA = $0 ? Date().addingTimeInterval(3600) : nil }))
            if routes.targetETA != nil {
                DatePicker("目标 ETA", selection: Binding(get: { routes.targetETA ?? .now }, set: { routes.targetETA = $0 }), in: Date()...)
                if let k = routes.requiredKnots { Text(String(format: "所需平均航速 %.1f kn", k)).font(.callout.monospacedDigit()) }
                else { Text(routes.active == nil ? "需要先激活航线" : "目标时刻已过或太近，或尚无定位").font(.caption).foregroundStyle(.secondary) }
            }
        }
        Section("本船轨迹") {
            Picker("保留时长", selection: Binding(get: { track.hours }, set: { track.hours = $0 })) {
                Text("关闭").tag(0); Text("1 h").tag(1); Text("6 h").tag(6); Text("24 h").tag(24)
            }
            LabeledContent("已记录", value: "\(track.points.count) 点")
            Button("清除轨迹", role: .destructive) { track.clear() }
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
