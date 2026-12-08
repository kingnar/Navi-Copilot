import Foundation
import Observation
import NaviCore

/// 本船历史航迹显示模式。
enum TrackStyle: String, CaseIterable, Identifiable {
    case solidFade, sixMinDots
    var id: String { rawValue }
    var title: String { self == .solidFade ? "渐隐实线" : "6 分钟圆点" }
}

/// 本船图形显示偏好（写 UserDefaults；纯显示偏好）。
@MainActor
@Observable
final class DisplayPrefs {
    /// 航迹 / 首中尾矢量时间（分钟，1 / 3 / 6 / 12 / 30）。
    var vectorMinutes: Double { didSet { UserDefaults.standard.set(vectorMinutes, forKey: "vectorMinutes") } }
    var straightVector: Bool { didSet { UserDefaults.standard.set(straightVector, forKey: "straightVector") } }
    var showHeadingLine: Bool { didSet { UserDefaults.standard.set(showHeadingLine, forKey: "showHeadingLine") } }
    /// 侧艏向线相对角：0 = 关，3 / 5 / 10。
    var sideHeadingDeg: Int { didSet { UserDefaults.standard.set(sideHeadingDeg, forKey: "sideHeadingDeg") } }
    /// 船中横线：auto = 助泊开、航行关。
    var beamLineMode: String { didSet { UserDefaults.standard.set(beamLineMode, forKey: "beamLineMode") } }
    var showTicks: Bool { didSet { UserDefaults.standard.set(showTicks, forKey: "showTicks") } }
    /// 预测校核的预测时长（秒）。
    var checkHorizon: Double { didSet { UserDefaults.standard.set(checkHorizon, forKey: "checkHorizon") } }
    /// 首中尾矢量模式：正交分量（默认） / 弯曲预测弧。
    var bodyVectorStyle: BodyVectorStyle { didSet { UserDefaults.standard.set(bodyVectorStyle.rawValue, forKey: "bodyVectorStyle") } }
    /// 历史航迹显示模式：渐隐实线 / 6 分钟时间点。
    var trackStyle: TrackStyle { didSet { UserDefaults.standard.set(trackStyle.rawValue, forKey: "trackStyle") } }
    /// 助泊预测船体虚线轮廓开关与时长（秒）。
    var showPredOutlines: Bool { didSet { UserDefaults.standard.set(showPredOutlines, forKey: "showPredOutlines") } }
    var predHorizonSeconds: Double { didSet { UserDefaults.standard.set(predHorizonSeconds, forKey: "predHorizonSeconds") } }
    /// 仅海图层的帧间有界平滑外推（≤ 2.5 s）。
    var smoothExtrapolate: Bool { didSet { UserDefaults.standard.set(smoothExtrapolate, forKey: "smoothExtrapolate") } }

    init() {
        let d = UserDefaults.standard
        let m = d.object(forKey: "vectorMinutes") as? Double ?? 6
        vectorMinutes = OwnShipDisplayPrefs.minuteChoices.contains(m) ? m : 6
        straightVector = d.object(forKey: "straightVector") as? Bool ?? false
        showHeadingLine = d.object(forKey: "showHeadingLine") as? Bool ?? true
        sideHeadingDeg = [0, 3, 5, 10].contains(d.integer(forKey: "sideHeadingDeg")) ? d.integer(forKey: "sideHeadingDeg") : 0
        beamLineMode = d.string(forKey: "beamLineMode") ?? "auto"
        showTicks = d.object(forKey: "showTicks") as? Bool ?? true
        let h = d.object(forKey: "checkHorizon") as? Double ?? 30
        checkHorizon = [15.0, 30, 60].contains(h) ? h : 30
        bodyVectorStyle = BodyVectorStyle(rawValue: d.string(forKey: "bodyVectorStyle") ?? "") ?? .orthogonalComponents
        trackStyle = TrackStyle(rawValue: d.string(forKey: "trackStyle") ?? "") ?? .solidFade
        showPredOutlines = d.object(forKey: "showPredOutlines") as? Bool ?? true
        let ph = d.object(forKey: "predHorizonSeconds") as? Double ?? 120
        predHorizonSeconds = [60.0, 120, 180, 360].contains(ph) ? ph : 120
        smoothExtrapolate = d.object(forKey: "smoothExtrapolate") as? Bool ?? true
    }

    /// NaviCore 图形生成器用的偏好值。
    var core: OwnShipDisplayPrefs {
        var p = OwnShipDisplayPrefs()
        p.vectorMinutes = vectorMinutes
        p.straightVector = straightVector
        p.showHeadingLine = showHeadingLine
        p.sideHeadingDeg = sideHeadingDeg > 0 ? Double(sideHeadingDeg) : nil
        p.beamLine = beamLineMode == "on" ? true : (beamLineMode == "off" ? false : nil)
        p.showTicks = showTicks
        p.bodyVectorStyle = bodyVectorStyle
        p.showPredOutlines = showPredOutlines
        p.predHorizonSeconds = predHorizonSeconds
        p.smoothExtrapolate = smoothExtrapolate
        return p
    }

    /// 矢量时间在 1 / 3 / 6 / 12 / 30 档之间步进（±1 档）。
    func stepMinutes(_ delta: Int) {
        let c = OwnShipDisplayPrefs.minuteChoices
        let i = c.firstIndex(of: vectorMinutes) ?? 2
        vectorMinutes = c[max(0, min(c.count - 1, i + delta))]
    }
}
