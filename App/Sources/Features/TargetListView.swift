import SwiftUI
import NaviCore

struct TargetListView: View {
    let model: ConnectionModel
    let settings: AppSettings
    var berthStore: BerthStore? = nil
    var onLocate: ((Double, Double) -> Void)? = nil

    @State private var onlyRisk = false
    @State private var searchText = ""
    @State private var maxRangeNm: Double = 0   // 0 = 不限
    @State private var selectedTarget: TargetRow?

    private var rows: [TargetRow] {
        model.rows.filter { r in
            // 未评估目标不能当作「安全」被「仅风险」过滤掉
            if onlyRisk, let lv = r.assessment?.level, lv < .caution { return false }
            if maxRangeNm > 0, let dist = r.assessment?.cpa.rangeMeters, dist > maxRangeNm * Units.metresPerNauticalMile { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                let hitName = r.target.name?.localizedCaseInsensitiveContains(q) ?? false
                let hitMMSI = String(r.target.mmsi).contains(q)
                if !hitName && !hitMMSI { return false }
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("仅看有风险（黄 / 红）", isOn: $onlyRisk)
                    Picker("距离过滤", selection: $maxRangeNm) {
                        Text("全部").tag(0.0)
                        Text("1 nm").tag(1.0)
                        Text("3 nm").tag(3.0)
                        Text("6 nm").tag(6.0)
                        Text("12 nm").tag(12.0)
                        Text("24 nm").tag(24.0)
                        Text("48 nm").tag(48.0)
                    }
                }
                if !model.safetyBroadcasts.isEmpty {
                    Section("安全广播（AIS Type 14）") {
                        ForEach(Array(model.safetyBroadcasts.suffix(10).enumerated()), id: \.offset) { _, m in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.text).font(.callout)
                                Text("MMSI \(m.mmsi)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !model.atonTargets.isEmpty {
                    Section("航标 / 基站（\(model.atonTargets.count)）") {
                        ForEach(model.atonTargets.prefix(12)) { a in
                            HStack {
                                Image(systemName: a.virtualAton ? "diamond" : "diamond.fill")
                                    .foregroundStyle(a.offPosition ? .red : .orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text((a.virtualAton ? "[虚拟] " : "") + (a.name ?? "\(a.mmsi)")).font(.callout.weight(.semibold))
                                    Text("MMSI \(a.mmsi)" + (a.offPosition ? " · 偏位警告" : "")).font(.caption2).foregroundStyle(a.offPosition ? .red : .secondary)
                                }
                                Spacer()
                                if let la = a.lat, let lo = a.lon, let onLocate {
                                    Button("定位") { onLocate(la, lo) }.buttonStyle(.bordered).controlSize(.mini)
                                }
                            }
                        }
                    }
                }
                Section("船舶目标（\(rows.count) / \(model.rows.count)）") {
                    ForEach(rows) { r in
                        Button { selectedTarget = r } label: { row(r) }
                            .buttonStyle(.plain)
                    }
                    if rows.isEmpty { Text("暂无匹配目标。连接数据源或启动「演示 +200 船」。").foregroundStyle(.secondary) }
                }
            }
            .searchable(text: $searchText, prompt: "船名或 MMSI")
            .navigationTitle("AIS 目标（\(model.rows.count)）")
            .sheet(item: $selectedTarget) { r in targetDetailSheet(r) }
        }
    }

    private func targetDetailSheet(_ r: TargetRow) -> some View {
        let t = r.target
        return NavigationStack {
            List {
                Section("基本信息") {
                    LabeledContent("船名", value: t.name ?? "未知")
                    LabeledContent("MMSI", value: String(t.mmsi))
                    if let call = t.callsign { LabeledContent("呼号", value: call) }
                    if let imo = t.imo { LabeledContent("IMO", value: String(imo)) }
                    if let dest = t.destination { LabeledContent("目的港", value: dest) }
                    if let dr = t.draughtMetres { LabeledContent("吃水", value: String(format: "%.1f m", dr)) }
                    if let d = t.dims { LabeledContent("尺寸", value: String(format: "%.0f × %.0f m", d.length, d.beam)) }
                }
                Section("动态与风险") {
                    LabeledContent("经纬度", value: String(format: "%.5f°, %.5f°", r.lat, r.lon))
                    if let sog = t.sogKnots { LabeledContent("SOG", value: Fmt.speed(sog, settings.speed)) }
                    if let cog = t.cogDeg { LabeledContent("COG", value: String(format: "%.1f°", cog)) }
                    if let hdg = t.headingDeg { LabeledContent("HDG", value: String(format: "%.0f°", hdg)) }
                    if let a = r.assessment {
                        LabeledContent("CPA", value: Fmt.distance(a.cpa.cpaMeters, settings.distance))
                        LabeledContent("TCPA", value: Fmt.tcpa(a.cpa.tcpaSeconds))
                    }
                }
                Section("操作") {
                    if let onLocate {
                        Button {
                            selectedTarget = nil
                            onLocate(r.lat, r.lon)
                        } label: { Label("在海图定位", systemImage: "scope") }
                    }
                    if let berthStore, t.dims != nil {
                        Button {
                            berthStore.stsTargetMMSI = t.mmsi
                            model.berthMode = true
                            selectedTarget = nil
                        } label: { Label("设为 STS 并靠目标", systemImage: "ferry") }
                    }
                }
            }
            .navigationTitle(t.name ?? "MMSI \(t.mmsi)")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { selectedTarget = nil } } }
        }
    }

    /// 风险级别：符号 + 文字，不单靠颜色。
    private static func symbol(_ l: RiskLevel) -> String {
        switch l { case .danger: "exclamationmark.triangle.fill"; case .caution: "exclamationmark.triangle"; case .safe: "triangle.fill"; case .receding: "triangle" }
    }
    private static func word(_ l: RiskLevel) -> String {
        switch l { case .danger: "危险"; case .caution: "注意"; case .safe: "安全"; case .receding: "远离" }
    }

    private func row(_ r: TargetRow) -> some View {
        let p = Palette.of(settings.theme)
        let lvl = r.assessment?.level ?? .receding
        let unassessed = r.assessment == nil
        return HStack(spacing: 10) {
            VStack(spacing: 2) {
                Image(systemName: unassessed ? "questionmark.triangle" : Self.symbol(lvl)).foregroundStyle(unassessed ? Color.secondary : Color(p.color(lvl)))
                Text(unassessed ? "未评估" : Self.word(lvl)).font(.caption2.weight(.semibold)).foregroundStyle(unassessed ? Color.secondary : Color(p.color(lvl)))
            }.frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.target.name ?? String(r.target.mmsi)).font(.body.weight(.semibold))
                Text("MMSI \(String(r.target.mmsi))\(r.target.isClassB ? " · B" : " · A")").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let a = r.assessment {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("CPA \(Fmt.distance(a.cpa.cpaMeters, settings.distance))").monospacedDigit()
                    Text("TCPA \(Fmt.tcpa(a.cpa.tcpaSeconds))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    if a.suppressedAsMoored { Text("系泊·已降级").font(.caption2).foregroundStyle(.secondary) }
                }
            } else { Text("本船位置过期 / 目标运动未知 / 目标位置过期").font(.caption2).multilineTextAlignment(.trailing).foregroundStyle(.secondary) }
        }
    }
}
