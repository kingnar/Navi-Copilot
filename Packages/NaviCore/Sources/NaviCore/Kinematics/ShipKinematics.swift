import Foundation

/// 船体系刚体运动学的唯一实现（SPEC §1、§4.2）。
///
/// 约定：x 向前、y 向右舷；r 右转为正（rad/s）；ψ 为真艏向（rad）。
/// 天线速度 (u, v) = (SOG·cos(COG−ψ), SOG·sin(COG−ψ))；船体系中任一点 P = (x, y)（相对天线）的速度为
///   u_P = u − r·y，v_P = v + r·x；
/// 换到 ENU：V_E = u_P·sinψ + v_P·cosψ，V_N = u_P·cosψ − v_P·sinψ。
/// 预测假设 (u, v, r) 在船体系中恒定（解析圆弧；r≈0 时为直线），**不含流**。
public struct ShipKinematics: Sendable, Equatable {
    public let u: Double, v: Double, r: Double, psi: Double

    public init(u: Double, v: Double, r: Double, psi: Double) {
        self.u = u; self.v = v; self.r = r; self.psi = psi
    }

    /// 由航行量构造。`rotDegPerMin` 为 nil（无 / 过期 / ±127）时 r = 0，调用方负责按需降级显示。
    public init(sogKnots: Double, cogDeg: Double, headingDeg: Double, rotDegPerMin: Double?) {
        let sog = sogKnots * Units.mpsPerKnot
        let rel = (cogDeg - headingDeg) * .pi / 180
        self.init(u: sog * cos(rel), v: sog * sin(rel), r: (rotDegPerMin ?? 0) * .pi / 10800, psi: headingDeg * .pi / 180)
    }

    /// r 小于此值按直线处理（rad/s，≈ 0.0002°/min）。
    public static let straightEpsilon = 1e-9

    // MARK: 速度

    /// 船体系点速度（m/s）。
    public func bodyVelocity(x: Double, y: Double) -> (u: Double, v: Double) { (u - r * y, v + r * x) }

    /// ENU 点速度（m/s）。
    public func velocity(x: Double, y: Double) -> Vec2 {
        let p = bodyVelocity(x: x, y: y)
        return Self.enu(u: p.u, v: p.v, psi: psi)
    }

    // MARK: 位置

    /// 船体系点相对天线的 ENU 偏移（当前艏向）。
    public func offset(x: Double, y: Double) -> Vec2 {
        Vec2(x * sin(psi) + y * cos(psi), x * cos(psi) - y * sin(psi))
    }

    /// t 秒后的艏向（度，不归一）。
    public func heading(after t: Double) -> Double { (psi + r * t) * 180 / .pi }

    /// 天线 t 秒内的 ENU 位移（解析闭式）。
    public func displacement(after t: Double) -> Vec2 { Self.displacement(u: u, v: v, r: r, psi: psi, t: t) }

    /// 船体系点 t 秒内相对其**当前位置**的 ENU 位移（轨迹起点为 (0, 0)）。
    public func displacement(ofBody x: Double, y: Double, after t: Double) -> Vec2 {
        let p = bodyVelocity(x: x, y: y)
        return Self.displacement(u: p.u, v: p.v, r: r, psi: psi, t: t)
    }

    /// 船体系点轨迹，相对该点当前位置，含 t = 0 与 t = horizon。
    public func trajectory(ofBody x: Double, y: Double, horizon: Double, step: Double) -> [Vec2] {
        guard horizon > 0, step > 0 else { return [Vec2(0, 0)] }
        var out: [Vec2] = []
        var t = 0.0
        while t < horizon - 1e-9 { out.append(displacement(ofBody: x, y: y, after: t)); t += step }
        out.append(displacement(ofBody: x, y: y, after: horizon))
        return out
    }

    // MARK: 支点

    /// 速度横向分量为零的纵向位置（相对天线，m，向前为正）：x = −v / r。|r| 过小返回 nil。
    /// 注意 v 是天线处横向速度；SEAiq / CaptMate 的「支点」同为该量（SEAiq 以船中为零点）。
    public var pivotX: Double? { abs(r) < 1e-6 ? nil : -v / r }

    // MARK: 共用公式

    /// 船体系 (u, v) → ENU。
    public static func enu(u: Double, v: Double, psi: Double) -> Vec2 {
        Vec2(u * sin(psi) + v * cos(psi), u * cos(psi) - v * sin(psi))
    }

    /// 恒 (u, v, r) 下 t 秒内的 ENU 位移（r≈0 退化为直线）。
    public static func displacement(u: Double, v: Double, r: Double, psi: Double, t: Double) -> Vec2 {
        if abs(r) < straightEpsilon {
            let w = enu(u: u, v: v, psi: psi)
            return Vec2(w.e * t, w.n * t)
        }
        let p1 = psi + r * t
        return Vec2((u * (cos(psi) - cos(p1)) + v * (sin(p1) - sin(psi))) / r,
                    (u * (sin(p1) - sin(psi)) - v * (cos(psi) - cos(p1))) / r)
    }

    /// 跨源位置与速度天线刚体运动学折算（F-03）：
    /// 当位置源天线 `posDims` 与速度源天线 `velDims` 不在同一点（船长/船宽一致但天线距船首/左舷不同）时，
    /// 将速度源测得的 `(sogKnots, cogDeg)` 按刚体转动 `v_P = v_V + ω × Δr` 折算到位置参考天线。
    public static func translateVelocity(
        sogKnots: Double,
        cogDeg: Double,
        headingDeg: Double?,
        rotDegPerMin: Double?,
        fromVelDims: ShipDimensions,
        toPosDims: ShipDimensions
    ) -> (sogKnots: Double, cogDeg: Double, translated: Bool) {
        // 两套天线在船体中的相对位置差：Δx = pos.toStern - vel.toStern（向前为正），Δy = pos.toPort - vel.toPort（向右舷为正）
        let dx = toPosDims.toStern - fromVelDims.toStern
        let dy = toPosDims.toPort - fromVelDims.toPort
        guard abs(dx) > 0.5 || abs(dy) > 0.5 else { return (sogKnots, cogDeg, false) }
        guard let hdg = headingDeg, let rot = rotDegPerMin else { return (sogKnots, cogDeg, false) }
        let kin = ShipKinematics(sogKnots: sogKnots, cogDeg: cogDeg, headingDeg: hdg, rotDegPerMin: rot)
        let pv = kin.bodyVelocity(x: dx, y: dy)
        let enuV = Self.enu(u: pv.u, v: pv.v, psi: kin.psi)
        let spd = enuV.length / Units.mpsPerKnot
        var cog = atan2(enuV.e, enuV.n) * 180 / .pi
        if cog < 0 { cog += 360 }
        return (spd, spd < 0.01 ? cogDeg : cog, true)
    }
}
