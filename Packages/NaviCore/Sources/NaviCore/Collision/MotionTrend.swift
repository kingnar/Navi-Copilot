import Foundation

/// 运动趋势方向：右 = 向右舷（右转 / 向右漂），左 = 向左舷。
public enum TrendSide: String, Sendable, Equatable { case steady, port, starboard }

public struct MotionTrend: Sendable, Equatable {
    public var side: TrendSide
    /// 趋势强（|ROT| ≥ 8°/min 或 |漂角| ≥ 10°）。
    public var strong: Bool
    /// 趋势来源于旋转（否则来源于漂角或平稳）。
    public var fromTurn: Bool
    /// ROT 是否可用（无 / 过期 / ±127 时为 false，不显示旋转趋势）。
    public var rotKnown: Bool
}

/// 趋势判定（带迟滞，防止临界值附近闪烁）。阈值均为未经实录标定的默认值，见 SPEC §7。
public struct TrendTracker: Sendable {
    public static let turnEnter = 2.0, turnExit = 1.5          // °/min，与 Prediction.isVisible 一致
    public static let driftEnter = 3.0, driftExit = 2.0        // °
    public static let driftMinSogKnots = 0.5
    public static let strongRot = 8.0, strongDrift = 10.0

    private var turn: TrendSide = .steady
    private var drift: TrendSide = .steady
    public init() {}

    /// 归一化到 (−180, 180]。
    public static func normalized(_ d: Double) -> Double {
        var x = d.truncatingRemainder(dividingBy: 360)
        if x > 180 { x -= 360 } else if x <= -180 { x += 360 }
        return x
    }

    /// `rotDegPerMin` 传 nil = ROT 不可用（无 / 过期 / ±127）。
    public mutating func update(sogKnots: Double, cogDeg: Double, headingDeg: Double?, rotDegPerMin: Double?) -> MotionTrend {
        if let r = rotDegPerMin {
            let a = abs(r)
            let limit = turn == .steady ? Self.turnEnter : Self.turnExit
            turn = a >= limit ? (r > 0 ? .starboard : .port) : .steady
        } else { turn = .steady }

        var beta = 0.0
        if let h = headingDeg, sogKnots >= Self.driftMinSogKnots {
            beta = Self.normalized(cogDeg - h)
            let a = abs(beta)
            let limit = drift == .steady ? Self.driftEnter : Self.driftExit
            drift = a >= limit ? (beta > 0 ? .starboard : .port) : .steady
        } else { drift = .steady }

        let strong = abs(rotDegPerMin ?? 0) >= Self.strongRot || abs(beta) >= Self.strongDrift
        if turn != .steady { return MotionTrend(side: turn, strong: strong, fromTurn: true, rotKnown: rotDegPerMin != nil) }
        return MotionTrend(side: drift, strong: strong, fromTurn: false, rotKnown: rotDegPerMin != nil)
    }
}
