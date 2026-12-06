import SwiftUI
import NaviCore

struct TargetListView: View {
    let model: ConnectionModel
    let settings: AppSettings
    @State private var onlyRisk = false

    private var rows: [TargetRow] {
        onlyRisk ? model.rows.filter { ($0.assessment?.level ?? .receding) >= .caution } : model.rows
    }

    var body: some View {
        NavigationStack {
            List {
                Toggle("仅看有风险（黄 / 红）", isOn: $onlyRisk)
                ForEach(rows) { r in row(r) }
                if rows.isEmpty { Text("暂无目标。连接数据源或启动「演示 +200 船」。").foregroundStyle(.secondary) }
            }
            .navigationTitle("AIS 目标（\(model.rows.count)）")
        }
    }

    private func row(_ r: TargetRow) -> some View {
        let p = Palette.of(settings.theme)
        let lvl = r.assessment?.level ?? .receding
        return HStack(spacing: 10) {
            Image(systemName: "triangle.fill").foregroundStyle(Color(p.color(lvl)))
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
            } else { Text("无本船位置").font(.caption).foregroundStyle(.secondary) }
        }
    }
}
