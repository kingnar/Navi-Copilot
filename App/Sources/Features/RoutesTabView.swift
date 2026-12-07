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
    @State private var stations: [TideStation] = []
    @State private var loadError: String?
    @AppStorage("tideStation") private var stationCode = ""
    @AppStorage("ukcChartDepth") private var chartDepth = 12.0
    @AppStorage("ukcDraft") private var draft = 10.0
    @AppStorage("ukcWave") private var wave = 0.0
    @AppStorage("ukcDatumOK") private var datumOK = false
    @AppStorage("ukcConfined") private var confined = true
    @AppStorage("ukcMin") private var ukcMin = 0.5
    @State private var tideDate = Date()
    @State private var showLegend = false

    var body: some View {
        NavigationStack {
            List {
                routeSection
                tideSection
            }
            .navigationTitle("航线与潮汐")
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.xml, .data]) { r in
                if case .success(let u) = r { routes.importFile(u) } else if case .failure(let e) = r { routes.note = e.localizedDescription }
            }
            .task { do { stations = try TideDatabase.bundled() } catch { loadError = "潮汐数据加载失败：\(error)" } }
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

    // MARK: 潮汐

    private var ownPos: (Double, Double)? { model.snapshot.position.map { ($0.value.latitude, $0.value.longitude) } }

    private var station: TideStation? {
        if let s = stations.first(where: { $0.portCode == stationCode }) { return s }
        if let p = ownPos { return TideDatabase.nearest(to: p.0, p.1, in: stations)?.0 }
        return nil
    }

    @ViewBuilder private var tideSection: some View {
        Section("潮汐（37 港调和推算）") {
            if let e = loadError { Text(e).foregroundStyle(.red) }
            Picker("测站", selection: $stationCode) {
                Text("自动（离本船最近，65 nm 内）").tag("")
                ForEach(stations) { Text($0.portName).tag($0.portCode) }
            }
            if let s = station { tideBody(s) }
            else { Text(stations.isEmpty ? "—" : "本船附近 65 nm 内没有测站，请手动选择。").foregroundStyle(.secondary) }
        }
        if let s = station { ukcSection(s) }
    }

    private func strengthColor(_ t: TideStrength) -> Color {
        switch t { case .superSpring: .red; case .spring: .orange; case .moderate: .blue; case .neap: .green }
    }

    @ViewBuilder private func tideBody(_ s: TideStation) -> some View {
        let nowT = Date().timeIntervalSince1970
        let tz = TimeZone(secondsFromGMT: (s.timezoneOffsetMin ?? 480) * 60) ?? .current
        let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c }()
        let day0 = cal.startOfDay(for: tideDate).timeIntervalSince1970
        let isToday = nowT >= day0 && nowT < day0 + 86400
        let lunar = LunarTide.info(for: Date(timeIntervalSince1970: day0 + 43200))
        let h = HarmonicTide.predictCm(s, unixSec: nowT) / 100
        // 日期选择
        HStack {
            Button { tideDate = cal.date(byAdding: .day, value: -1, to: tideDate) ?? tideDate } label: { Image(systemName: "chevron.left") }.buttonStyle(.bordered)
            DatePicker("", selection: $tideDate, displayedComponents: .date).labelsHidden().environment(\.timeZone, tz)
            Button { tideDate = cal.date(byAdding: .day, value: 1, to: tideDate) ?? tideDate } label: { Image(systemName: "chevron.right") }.buttonStyle(.bordered)
            Spacer()
            Button("今天") { tideDate = Date() }.buttonStyle(.bordered)
        }
        // 农历与潮汛
        HStack(spacing: 10) {
            Image(systemName: lunar.moonPhaseSymbol).font(.title3).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(lunar.lunarText) · \(lunar.moonPhaseName)").font(.subheadline.bold())
                Text(lunar.strength.hint).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Text(lunar.strength.rawValue).font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                .background(strengthColor(lunar.strength).opacity(0.2), in: Capsule()).foregroundStyle(strengthColor(lunar.strength))
            Button { showLegend = true } label: { Image(systemName: "info.circle") }.buttonStyle(.plain)
        }
        .sheet(isPresented: $showLegend) { TideLegendSheet() }
        VStack(alignment: .leading, spacing: 4) {
            if isToday { Text(String(format: "现在 %.2f m", h)).font(.title2.bold().monospacedDigit()) }
            Text("基准面：\(s.benchmark ?? "当地潮高基准面")（预报潮高相对此面）").font(.caption).foregroundStyle(.secondary)
            Text(String(format: "估算 ±%.0f cm（拟合 RMSE，最大约 20 cm）；纯天文潮，不含气象增减水。", s.fitRmseCm ?? 20)).font(.caption).foregroundStyle(.orange)
        }
        // 乘潮窗口：UKC ≥ 要求值的时段（需已核对水深基准）
        let sog = model.snapshot.velocity?.fresh == true ? (model.snapshot.velocity?.value.sogKnots ?? 0) : 0
        let squat = UKC.squatM(speedKnots: sog, confined: confined)
        let step = 600.0
        let buckets: [(t0: Double, safe: Bool)] = stride(from: 0.0, to: 86400, by: step).map { off in
            let tideM = HarmonicTide.predictCm(s, unixSec: day0 + off + step / 2) / 100
            let r = UKC.compute(.init(chartDepthM: chartDepth, tideHeightM: tideM, draftM: draft, squatM: squat, waveAllowanceM: wave,
                                      tideRmseM: (s.fitRmseCm ?? 20) / 100, datumConfirmed: datumOK))
            if case .clearance(let m, _) = r { return (off, m >= ukcMin) }
            return (off, false)
        }
        let pts = stride(from: 0.0, through: 86400, by: 600).map { off in (off / 3600, HarmonicTide.predictCm(s, unixSec: day0 + off) / 100) }
        Chart {
            if datumOK { ForEach(buckets.filter(\.safe), id: \.t0) { b in
                RectangleMark(xStart: .value("s", b.t0 / 3600), xEnd: .value("e", (b.t0 + step) / 3600)).foregroundStyle(.green.opacity(0.2))
            } }
            ForEach(pts, id: \.0) { LineMark(x: .value("小时", $0.0), y: .value("潮高 m", $0.1)) }
            if isToday { RuleMark(x: .value("现在", (nowT - day0) / 3600)).foregroundStyle(.secondary) }
        }
        .chartXScale(domain: 0...24).chartXAxis { AxisMarks(values: [0, 6, 12, 18, 24]) }
        .chartXAxisLabel("测站当地时间（时）").frame(height: 160)
        if datumOK {
            let w = Self.windows(buckets.map { ($0.t0, $0.safe) }, step: step, day0: day0, tz: tz)
            Text(w.isEmpty ? "当日无满足 UKC ≥ \(String(format: "%.2f", ukcMin)) m 的乘潮时段（按当前水深 / 吃水 / 下沉量 / 波浪裕度）。" : "乘潮窗口（UKC ≥ \(String(format: "%.2f", ukcMin)) m）：" + w.joined(separator: "、"))
                .font(.caption).foregroundStyle(w.isEmpty ? Color.orange : Color.green)
            Stepper(value: $ukcMin, in: 0...3, step: 0.05) { Text(String(format: "最小 UKC 要求 %.2f m（默认值无依据，按公司 / 港口规定改）", ukcMin)).font(.caption) }
        } else {
            Text("乘潮窗口需要先在下方「富余水深」里填海图水深、吃水并勾选水深基准已核对。").font(.caption).foregroundStyle(.secondary)
        }
        ForEach(Array(HarmonicTide.extremes(s, from: day0, to: day0 + 86400).enumerated()), id: \.offset) { _, e in
            HStack {
                Text(e.isHigh ? "高潮" : "低潮")
                Spacer()
                Text(Self.hhmm(e.unixSec, tz)).monospacedDigit()
                Text(String(format: "%.2f m", e.heightCm / 100)).monospacedDigit().frame(width: 70, alignment: .trailing)
            }
        }
        Text("时间为测站当地时间（UTC\(String(format: "%+d", (s.timezoneOffsetMin ?? 480) / 60))）；高低潮时间由 6 分钟步长细化，约 ±数分钟。潮汛等级是农历日经验分级，不是官方预报。").font(.caption).foregroundStyle(.secondary)
    }

    private static func windows(_ b: [(Double, Bool)], step: Double, day0: Double, tz: TimeZone) -> [String] {
        var out: [String] = [], start: Double?
        for (t, ok) in b {
            if ok, start == nil { start = t }
            if !ok, let s0 = start { out.append("\(hhmm(day0 + s0, tz))–\(hhmm(day0 + t, tz))"); start = nil }
        }
        if let s0 = start { out.append("\(hhmm(day0 + s0, tz))–24:00") }
        return out
    }

    @ViewBuilder private func ukcSection(_ s: TideStation) -> some View {
        let now = Date().timeIntervalSince1970
        let sog = model.snapshot.velocity?.fresh == true ? (model.snapshot.velocity?.value.sogKnots ?? 0) : 0
        let squat = UKC.squatM(speedKnots: sog, confined: confined)
        let input = UKC.Input(chartDepthM: chartDepth, tideHeightM: HarmonicTide.predictCm(s, unixSec: now) / 100, draftM: draft,
                              squatM: squat, waveAllowanceM: wave, tideRmseM: (s.fitRmseCm ?? 20) / 100, datumConfirmed: datumOK)
        Section("富余水深（UKC）估算") {
            Stepper(value: $chartDepth, in: 0...60, step: 0.1) { Text(String(format: "海图水深 %.1f m", chartDepth)) }
            Stepper(value: $draft, in: 0...30, step: 0.1) { Text(String(format: "吃水 %.1f m", draft)) }
            Stepper(value: $wave, in: 0...5, step: 0.1) { Text(String(format: "波浪等裕度 %.1f m（手动）", wave)) }
            Toggle("受限航道（下沉量分母 50）", isOn: $confined)
            Toggle("已核对：海图水深基准 = 本站潮高基准面", isOn: $datumOK)
            switch UKC.compute(input) {
            case .datumUnconfirmed:
                Text("水深基准与潮高基准未核对：只显示潮高，不给 UKC。海图水深基准（S-57 的 SDAT）常与潮高基准不同，须确认后再勾选。").font(.caption).foregroundStyle(.orange)
            case .clearance(let m, let pct):
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "UKC ≈ %.2f m（%.0f%% 吃水）", m, pct)).font(.title3.bold().monospacedDigit()).foregroundStyle(m < 0 ? Color.red : .primary)
                    Text(String(format: "= 水深 %.1f + 潮高 %.2f − 吃水 %.1f − 下沉量 %.2f（SOG %.1f kn）− 波浪 %.1f − 潮高不确定度 %.2f", chartDepth, input.tideHeightM, draft, squat, sog, wave, input.tideRmseM))
                        .font(.caption).foregroundStyle(.secondary)
                    Text("估算值，不含气象增减水与潮流；不替代正规富余水深核算。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private static func hhmm(_ t: Double, _ tz: TimeZone) -> String {
        let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "HH:mm"; return f.string(from: Date(timeIntervalSince1970: t))
    }
}

private struct TideLegendSheet: View {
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
