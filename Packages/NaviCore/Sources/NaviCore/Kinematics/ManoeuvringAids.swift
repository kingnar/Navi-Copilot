import Foundation

/// 扫海宽度（Swept Path）结果：左右外缘包络线 + 漂角 + 有效占道船宽。
public struct SweptPathResult: Sendable, Equatable {
    /// 漂角 β = COG − HDG（度，归一到 (-180, 180]）。
    public var driftAngleDeg: Double
    /// 有效占道船宽（m）：W_eff = L·|sinβ| + B·|cosβ|。
    public var effectiveWidthMeters: Double
    /// 左舷侧最外缘包络线（ENU m，相对当前参考天线）。
    public var portBoundary: [Vec2]
    /// 右舷侧最外缘包络线（ENU m，相对当前参考天线）。
    public var starboardBoundary: [Vec2]
}

/// 试验转向（Trial ROT）计算结果。
public struct TrialROTResult: Sendable, Equatable {
    public var rotDegPerMin: Double
    /// 瞬时回转半径 R = V / |ω|（m）；|ROT| 过小或 SOG < 1 kn 时为 nil。
    public var turningRadiusMeters: Double?
    /// 预测轨迹点（ENU m，相对操纵中心）。
    public var path: [Vec2]
}

/// 等距圈描述（ENU m）。
public struct RangeRing: Sendable, Equatable {
    public var radiusMeters: Double
    public var label: String
    public var points: [Vec2]
}

/// EBL / VRM 计算结果。
public struct EBLVRMResult: Sendable, Equatable {
    public var bearingDeg: Double
    public var distanceMeters: Double
}

/// 加减速趋势与停船估算（B 组：30/60/120 s 滑动窗口）。
public struct StoppingEstimate: Sendable, Equatable {
    /// 纵向加速度（kn/min，正=加速，负=减速）。
    public var accelKnotsPerMin: Double
    /// 预计停船时间（秒）；非减速（accel >= -0.25 kn/min）为 nil。
    public var timeToStopSeconds: Double?
    /// 预计停船滑行距离（米）；恒减速度假设：S = V₀² / (2·|a|)。
    public var distanceToStopMeters: Double?
}

/// 引航操纵辅助纯数学计算集（扫海宽度、试验 ROT、等距圈、EBL/VRM、停船估算）。
public enum ManoeuvringAids {
    /// 1. 扫海宽度（Swept Path）：沿预测轨迹（上限 6 min）计算船体最外缘左右包络线与有效占道船宽。
    public static func sweptPath(
        sogKnots: Double,
        cogDeg: Double,
        headingDeg: Double,
        rotDegPerMin: Double?,
        dims: ShipDimensions,
        horizonSeconds: Double = 360
    ) -> SweptPathResult? {
        let horizon = min(360.0, max(30.0, horizonSeconds))
        guard sogKnots >= 0.15 || abs(rotDegPerMin ?? 0) >= 2.0 else { return nil }
        var beta = (cogDeg - headingDeg).truncatingRemainder(dividingBy: 360)
        if beta > 180 { beta -= 360 } else if beta <= -180 { beta += 360 }
        let br = beta * .pi / 180
        let wEff = dims.length * abs(sin(br)) + dims.beam * abs(cos(br))

        let kin = ShipKinematics(sogKnots: sogKnots, cogDeg: cogDeg, headingDeg: headingDeg, rotDegPerMin: rotDegPerMin)
        let n = max(6, min(72, Int((horizon / 10).rounded(.up))))
        let halfW = wEff * 0.5
        let xC = (dims.toBow - dims.toStern) / 2
        let yC = (dims.toStarboard - dims.toPort) / 2

        var centers: [Vec2] = []
        centers.reserveCapacity(n + 1)
        for i in 0...n {
            let t = horizon * Double(i) / Double(n)
            centers.append(kin.offset(x: xC, y: yC) + kin.displacement(ofBody: xC, y: yC, after: t))
        }
        var portPts: [Vec2] = [], stbdPts: [Vec2] = []
        for i in 0..<centers.count {
            let dir: Vec2
            if i + 1 < centers.count { dir = centers[i + 1] - centers[i] }
            else { dir = centers[i] - centers[i - 1] }
            let len = dir.length
            let u = len > 1e-6 ? Vec2(dir.e / len, dir.n / len) : Vec2(sin(cogDeg * .pi / 180), cos(cogDeg * .pi / 180))
            // 左法线 (-u.n, u.e)，右法线 (u.n, -u.e)
            let leftN = Vec2(-u.n, u.e)
            portPts.append(centers[i] + leftN * halfW)
            stbdPts.append(centers[i] - leftN * halfW)
        }
        return SweptPathResult(driftAngleDeg: beta, effectiveWidthMeters: wEff, portBoundary: portPts, starboardBoundary: stbdPts)
    }

    /// 2. 试验 ROT（Trial ROT ±30°/min）：仅在 SOG ≥ 1.0 kn 时计算转弯半径与橙色试验弧。
    public static func trialROT(
        sogKnots: Double,
        cogDeg: Double,
        headingDeg: Double,
        trialRotDegPerMin: Double,
        dims: ShipDimensions?,
        horizonSeconds: Double = 360
    ) -> TrialROTResult? {
        guard sogKnots >= 1.0 else { return nil }
        let xC = dims.map { ($0.toBow - $0.toStern) / 2 } ?? 0
        let yC = dims.map { ($0.toStarboard - $0.toPort) / 2 } ?? 0
        let kin = ShipKinematics(sogKnots: sogKnots, cogDeg: cogDeg, headingDeg: headingDeg, rotDegPerMin: trialRotDegPerMin)
        let origin = kin.offset(x: xC, y: yC)
        let rAbs = abs(kin.r)
        let radius = rAbs > 1e-6 ? (sogKnots * Units.mpsPerKnot) / rAbs : nil
        let tLimit = rAbs > 1e-6 ? min(horizonSeconds, (120.0 * .pi / 180) / rAbs) : horizonSeconds
        let n = max(8, min(90, Int((tLimit / 5).rounded(.up))))
        let pts = (0...n).map { i -> Vec2 in
            let t = tLimit * Double(i) / Double(n)
            return origin + kin.displacement(ofBody: xC, y: yC, after: t)
        }
        return TrialROTResult(rotDegPerMin: trialRotDegPerMin, turningRadiusMeters: radius, path: pts)
    }

    /// 3. 等距圈：围绕中心点生成 `count` 圈同心多边形（每圈 64 边）。
    public static func rangeRings(center: Vec2 = Vec2(0, 0), stepMeters: Double, count: Int) -> [RangeRing] {
        guard stepMeters > 0, count > 0 else { return [] }
        let capped = min(12, count)
        return (1...capped).map { idx in
            let r = stepMeters * Double(idx)
            let pts = (0...64).map { k -> Vec2 in
                let a = Double(k) * 2.0 * .pi / 64.0
                return center + Vec2(r * sin(a), r * cos(a))
            }
            let lbl = r >= 926 ? String(format: "%.2f nm", r / Units.metresPerNauticalMile) : String(format: "%.0f m", r)
            return RangeRing(radiusMeters: r, label: lbl, points: pts)
        }
    }

    /// 4. EBL / VRM 计算（真方位 0–360° 与大圆距离 m）。
    public static func eblVrm(fromLat: Double, fromLon: Double, toLat: Double, toLon: Double) -> EBLVRMResult {
        EBLVRMResult(
            bearingDeg: Geo.bearing(fromLat, fromLon, toLat, toLon),
            distanceMeters: Geo.distanceMeters(fromLat, fromLon, toLat, toLon)
        )
    }
}

/// 滑动窗口加减速与停船距离估算器（B 组：默认 60 s 窗口，支持 30/60/120 s）。
public struct StoppingEstimator: Sendable {
    /// 可信的最大纵向加减速度（kn/min）。超过它多半是 SOG 跳变 / GNSS 毛刺，不据此估停船距离（审核 S2-6）。
    public static let maxCredibleAccelKnPerMin = 15.0
    public var windowSeconds: Double
    private var samples: [(t: Double, sogKnots: Double)] = []

    public init(windowSeconds: Double = 60) { self.windowSeconds = windowSeconds }

    public mutating func reset() { samples.removeAll() }

    public mutating func update(sogKnots: Double, at t: Double) -> StoppingEstimate? {
        if let last = samples.last, t < last.t { reset() }
        samples.append((t, sogKnots))
        samples.removeAll { t - $0.t > max(10, windowSeconds) }
        guard samples.count >= 4, let first = samples.first else { return nil }
        let span = t - first.t
        guard span >= min(15, windowSeconds * 0.4) else { return nil }
        // 普通最小二乘线性回归计算 d(SOG)/dt
        let n = Double(samples.count)
        let meanT = samples.reduce(0.0) { $0 + $1.t } / n
        let meanV = samples.reduce(0.0) { $0 + $1.sogKnots } / n
        var num = 0.0, den = 0.0
        for s in samples {
            let dt = s.t - meanT
            num += dt * (s.sogKnots - meanV)
            den += dt * dt
        }
        guard den > 1e-6 else { return nil }
        let accelKnPerMin = (num / den) * 60.0
        guard abs(accelKnPerMin) <= Self.maxCredibleAccelKnPerMin else {
            return StoppingEstimate(accelKnotsPerMin: accelKnPerMin, timeToStopSeconds: nil, distanceToStopMeters: nil)
        }
        // 仅当显著减速 (|a| >= 0.25 kn/min 且为负) 且当前 SOG >= 0.5 kn 时估算停船时间与滑行距离
        guard accelKnPerMin <= -0.25, sogKnots >= 0.5 else {
            return StoppingEstimate(accelKnotsPerMin: accelKnPerMin, timeToStopSeconds: nil, distanceToStopMeters: nil)
        }
        let decelMps2 = abs(accelKnPerMin) * Units.mpsPerKnot / 60.0
        let vMps = sogKnots * Units.mpsPerKnot
        let tts = vMps / decelMps2
        let dts = 0.5 * vMps * tts
        return StoppingEstimate(accelKnotsPerMin: accelKnPerMin, timeToStopSeconds: tts, distanceToStopMeters: dts)
    }
}
