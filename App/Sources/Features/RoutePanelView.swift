import SwiftUI
import NaviCore

/// 海图上的激活航线读数：XTE / DTG / ETA / 下一点。
struct RoutePanelView: View {
    let store: RouteStore
    let settings: AppSettings

    var body: some View {
        if let r = store.active, let p = store.progress {
            let pal = Palette.of(settings.theme)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(r.name).font(.headline)
                    Spacer()
                    Text("→ \(p.nextWaypoint.name.isEmpty ? "点 \(p.leg + 2)" : p.nextWaypoint.name)").font(.callout)
                }
                if p.arrived { Text("已到达终点").font(.callout.weight(.semibold)).foregroundStyle(Color(pal.safe)) }
                HStack(spacing: 14) {
                    let xte = p.xteMeters / 1852
                    Text(String(format: "XTE %.2f nm %@", abs(xte), xte >= 0 ? "右" : "左")).foregroundStyle(store.xteExceeded ? Color(pal.danger) : .primary)
                    Text(String(format: "DTG %.2f nm", p.distanceToNextMeters / 1852))
                    if let wol = p.distanceToWOLMeters {
                        Text(String(format: "WOL %.0f m", wol)).foregroundStyle(wol < 200 ? Color(pal.caution) : .secondary)
                    }
                    Text(String(format: "余 %.1f nm", p.remainingMeters / 1852))
                    Text(String(format: "BRG %.0f°", p.legBearingDeg))
                }.font(.callout.monospacedDigit())
                HStack {
                    if let s = p.etaSeconds { Text("ETA \(Self.eta(s))").font(.callout.monospacedDigit()) }
                    else { let s = p.remainingMeters / (store.plannedKnots * Units.mpsPerKnot); Text("ETA \(Self.eta(s))（按计划 \(String(format: "%.1f", store.plannedKnots)) kn）").font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
                    if let k = store.requiredKnots { Text(String(format: "需 %.1f kn", k)).font(.callout.monospacedDigit()) }
                    if store.xteExceeded { Text("偏离航线超限").font(.callout.weight(.semibold)).foregroundStyle(Color(pal.danger)) }
                }
            }
            .padding(10).frame(maxWidth: 430, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private static func eta(_ s: Double) -> String {
        let d = Date(timeIntervalSinceNow: s)
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return "\(f.string(from: d))（\(Int(s) / 3600) h \(Int(s) % 3600 / 60) min 后）"
    }
}
