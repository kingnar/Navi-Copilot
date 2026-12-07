import SwiftUI
import UIKit
import NaviCore

/// 24 小时潮高曲线：长按 0.12 s 后左右拖动读取任意时刻潮高（15 分钟吸附，带触感），松手游标回到「现在」。
/// 先长按再拖，避免与外层列表的纵向滚动抢手势。
struct TideScrubChart: View {
    let curve: TideCurve
    /// 乘潮阈值（m）；nil = 不画乘潮窗口。
    var thresholdM: Double?
    var nowHour: Double?
    @Binding var activeHour: Double?
    @State private var scrubbing = false
    @State private var lastQuarter = -1
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let l: CGFloat = 8, r: CGFloat = 8, t: CGFloat = 20, b: CGFloat = 20
            let pw = max(10, w - l - r), ph = max(10, h - t - b)
            let lo = min(curve.minM, thresholdM ?? curve.minM) - 0.3, hi = max(curve.maxM, thresholdM ?? curve.maxM) + 0.4
            let x: (Double) -> CGFloat = { l + CGFloat(max(0, min(24, $0)) / 24) * pw }
            let y: (Double) -> CGFloat = { t + ph * (1 - CGFloat(($0 - lo) / max(0.5, hi - lo))) }
            let shownHour = activeHour ?? nowHour

            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    let bottom = t + ph
                    if let th = thresholdM {
                        for iv in curve.safeIntervals(thresholdM: th) {
                            let rect = CGRect(x: x(iv.startHour), y: t, width: max(2, x(iv.endHour) - x(iv.startHour)), height: ph)
                            ctx.fill(Path(rect), with: .color((iv.isFlood ? Color.green : Color.orange).opacity(0.2)))
                        }
                        var line = Path(); line.move(to: CGPoint(x: l, y: y(th))); line.addLine(to: CGPoint(x: l + pw, y: y(th)))
                        ctx.stroke(line, with: .color(.green.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    for g in [0.0, 6, 12, 18, 24] {
                        var p = Path(); p.move(to: CGPoint(x: x(g), y: t)); p.addLine(to: CGPoint(x: x(g), y: bottom))
                        ctx.stroke(p, with: .color(.secondary.opacity(0.2)), lineWidth: 0.5)
                    }
                    var path = Path()
                    for (i, v) in curve.samples.enumerated() {
                        let pt = CGPoint(x: x(Double(i) * 0.25), y: y(v))
                        i == 0 ? path.move(to: pt) : path.addLine(to: pt)
                    }
                    var fill = path
                    fill.addLine(to: CGPoint(x: x(24), y: bottom)); fill.addLine(to: CGPoint(x: x(0), y: bottom)); fill.closeSubpath()
                    ctx.fill(fill, with: .linearGradient(Gradient(colors: [.blue.opacity(0.22), .blue.opacity(0.02)]),
                                                        startPoint: CGPoint(x: 0, y: t), endPoint: CGPoint(x: 0, y: bottom)))
                    ctx.stroke(path, with: .color(.blue), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    for e in curve.extremes {
                        let c = CGPoint(x: x(e.hour), y: y(e.heightM))
                        let rect = CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)
                        ctx.fill(Path(ellipseIn: rect), with: .color(.white))
                        ctx.stroke(Path(ellipseIn: rect), with: .color(e.isHigh ? .blue : .gray), lineWidth: 1.8)
                    }
                    if let sh = shownHour {
                        var cur = Path(); cur.move(to: CGPoint(x: x(sh), y: t - 4)); cur.addLine(to: CGPoint(x: x(sh), y: bottom))
                        ctx.stroke(cur, with: .color(.blue.opacity(0.9)), lineWidth: scrubbing ? 2 : 1.4)
                        let c = CGPoint(x: x(sh), y: y(curve.height(atHour: sh)))
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)), with: .color(.blue.opacity(0.2)))
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)), with: .color(.blue))
                    }
                }
                ForEach(Array(curve.extremes.prefix(6).enumerated()), id: \.offset) { _, e in
                    let ry = y(e.heightM)
                    Text(String(format: "%@ %@·%.2f", e.isHigh ? "H" : "L", Self.hhmm(e.hour), e.heightM))
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
                        .position(x: min(max(x(e.hour), 40), w - 40), y: e.isHigh ? max(9, ry - 13) : min(h - 28, ry + 13))
                }
                ForEach([0, 6, 12, 18, 24], id: \.self) { hh in
                    Text(String(format: "%02d:00", hh)).font(.system(size: 10)).monospacedDigit().foregroundStyle(.tertiary)
                        .position(x: min(max(x(Double(hh)), 20), w - 20), y: h - 8)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                LongPressGesture(minimumDuration: 0.12).sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { phase in
                        switch phase {
                        case .first(true): if !scrubbing { scrubbing = true; haptic.impactOccurred() }
                        case .second(true, let drag?):
                            scrubbing = true
                            let q = Int((max(0, min(24, Double((drag.location.x - l) / pw) * 24)) * 4).rounded())
                            if q != lastQuarter { lastQuarter = q; haptic.impactOccurred() }
                            activeHour = Double(q) * 0.25
                        default: break
                        }
                    }
                    .onEnded { _ in lastQuarter = -1; scrubbing = false; withAnimation(.easeOut(duration: 0.25)) { activeHour = nil } }
            )
        }
        .frame(height: 170)
    }

    static func hhmm(_ h: Double) -> String {
        if h >= 23.999 { return "24:00" }
        let m = Int((h * 60).rounded()) % 1440; return String(format: "%02d:%02d", m / 60, m % 60)
    }
}
