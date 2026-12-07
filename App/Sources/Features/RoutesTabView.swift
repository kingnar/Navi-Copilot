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

    @ViewBuilder private func tideBody(_ s: TideStation) -> some View {
        let now = Date().timeIntervalSince1970
        let h = HarmonicTide.predictCm(s, unixSec: now) / 100
        let tz = TimeZone(secondsFromGMT: (s.timezoneOffsetMin ?? 480) * 60) ?? .current
        VStack(alignment: .leading, spacing: 4) {
            Text(String(format: "现在 %.2f m", h)).font(.title2.bold().monospacedDigit())
            Text("基准面：\(s.benchmark ?? "当地潮高基准面")（预报潮高相对此面）").font(.caption).foregroundStyle(.secondary)
            Text(String(format: "估算 ±%.0f cm（拟合 RMSE，最大约 20 cm）；纯天文潮，不含气象增减水。", s.fitRmseCm ?? 20)).font(.caption).foregroundStyle(.orange)
        }
        let pts = stride(from: 0.0, through: 24 * 3600, by: 600).map { off in (off / 3600, HarmonicTide.predictCm(s, unixSec: now + off) / 100) }
        Chart {
            ForEach(pts, id: \.0) { LineMark(x: .value("小时", $0.0), y: .value("潮高 m", $0.1)) }
            RuleMark(x: .value("现在", 0)).foregroundStyle(.secondary)
        }
        .chartXAxisLabel("未来小时").frame(height: 150)
        ForEach(Array(HarmonicTide.extremes(s, from: now, to: now + 24 * 3600).enumerated()), id: \.offset) { _, e in
            HStack {
                Text(e.isHigh ? "高潮" : "低潮")
                Spacer()
                Text(Self.hhmm(e.unixSec, tz)).monospacedDigit()
                Text(String(format: "%.2f m", e.heightCm / 100)).monospacedDigit().frame(width: 70, alignment: .trailing)
            }
        }
        Text("时间为测站当地时间（UTC\(String(format: "%+d", (s.timezoneOffsetMin ?? 480) / 60))）；高低潮时间由 6 分钟步长细化，约 ±数分钟。").font(.caption).foregroundStyle(.secondary)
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
