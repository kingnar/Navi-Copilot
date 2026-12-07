import Foundation

/// 助泊矢量放大档位：V_ref = 使矢量恰好等于一个船长的速度（m/s）。
public enum VectorScale: String, Sendable, CaseIterable {
    case standard, large, xlarge
    public var vRef: Double { switch self { case .standard: 0.5; case .large: 0.3; case .xlarge: 0.2 } }
}

public enum VectorPoint: String, Sendable { case bow, mid, stern }

public struct ShipVector: Sendable, Equatable {
    public var point: VectorPoint
    /// 起点（ENU，相对天线）。
    public var origin: Vec2
    /// 该点速度（ENU，m/s）。
    public var velocity: Vec2
    /// 船体系横向分量 v_P（m/s，右舷为正）。
    public var lateral: Double
    public var speed: Double { velocity.length }
    /// 左 / 右（按横向分量，死区内为 steady）。
    public var side: TrendSide
}

public enum ShipVectors {
    public static let lateralDeadband = 0.03     // m/s
    public static let speedDeadband = 0.02       // m/s，低于此不画线
    public static let capLengths = 2.0           // 单条上限 = 2 倍船长

    /// 船体系点速度：u_P = u − r·y，v_P = v + r·x（SPEC §1）。
    public static func pointVelocity(u: Double, v: Double, r: Double, x: Double, y: Double) -> (u: Double, v: Double) {
        (u - r * y, v + r * x)
    }

    /// 矢量显示长度（m）；低于速度死区返回 nil。严格与速度成正比，仅受封顶限制。
    public static func length(speed: Double, shipLength: Double, scale: VectorScale) -> Double? {
        guard speed >= speedDeadband, shipLength > 0 else { return nil }
        return min(speed * shipLength / scale.vRef, capLengths * shipLength)
    }

    /// 船首 / 船中 / 船尾的速度矢量。ROT 不可用或 |ROT| 小于阈值时由调用方决定不显示。
    public static func compute(sogKnots: Double, cogDeg: Double, headingDeg: Double, rotDegPerMin: Double, dims: ShipDimensions) -> [ShipVector] {
        let psi = headingDeg * .pi / 180, s = sin(psi), c = cos(psi)
        let sog = sogKnots * Units.mpsPerKnot, rel = (cogDeg - headingDeg) * .pi / 180
        let u = sog * cos(rel), v = sog * sin(rel)
        let r = rotDegPerMin * .pi / 10800
        let yC = (dims.toStarboard - dims.toPort) / 2
        let pts: [(VectorPoint, Double)] = [(.bow, dims.toBow), (.mid, (dims.toBow - dims.toStern) / 2), (.stern, -dims.toStern)]
        return pts.map { p, x in
            let pv = pointVelocity(u: u, v: v, r: r, x: x, y: yC)
            let ve = pv.u * s + pv.v * c, vn = pv.u * c - pv.v * s
            let side: TrendSide = abs(pv.v) < lateralDeadband ? .steady : (pv.v > 0 ? .starboard : .port)
            return ShipVector(point: p, origin: Vec2(x * s + yC * c, x * c - yC * s), velocity: Vec2(ve, vn), lateral: pv.v, side: side)
        }
    }
}
