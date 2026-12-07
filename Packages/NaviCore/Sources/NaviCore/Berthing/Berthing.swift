import Foundation

/// 靠泊精度等级（SPEC §3）。阈值待 M1.5 实录标定，标定前界面写「未经实测标定」。
public enum BerthPrecision: String, Sendable, Equatable { case aisLevel, terminalLevel, uncalibrated }

public enum BerthAlert: Int, Sendable, Comparable {
    case ok = 0, caution, danger
    public static func < (a: BerthAlert, b: BerthAlert) -> Bool { a.rawValue < b.rawValue }
}

/// 一次靠泊计算的输入（均为已融合、已通过新鲜度检查的量；无效量传 nil，不得用默认值代替）。
public struct BerthInput: Sendable {
    public var lat: Double, lon: Double           // 参考天线位置
    public var sogKnots: Double, cogDeg: Double
    public var headingDeg: Double?
    public var rot: ROTStatus?                    // nil = 无 ROT（−128 或过期）
    public var rotSigmaDegPerMin: Double?
    public var dims: ShipDimensions
    public var precision: BerthPrecision
    public init(lat: Double, lon: Double, sogKnots: Double, cogDeg: Double, headingDeg: Double?, rot: ROTStatus?,
                rotSigmaDegPerMin: Double? = nil, dims: ShipDimensions, precision: BerthPrecision = .uncalibrated) {
        self.lat = lat; self.lon = lon; self.sogKnots = sogKnots; self.cogDeg = cogDeg; self.headingDeg = headingDeg
        self.rot = rot; self.rotSigmaDegPerMin = rotSigmaDegPerMin; self.dims = dims; self.precision = precision
    }
}

public enum KeyPointID: String, Sendable, CaseIterable {
    case bow, stern, bowPort, bowStarboard, sternPort, sternStarboard
}

public struct KeyPointResult: Sendable, Equatable {
    public var id: KeyPointID
    /// 水域侧为正；< 0 = 越线。
    public var distance: Double
    /// 靠拢为正（m/s）。
    public var approachSpeed: Double
    /// 横移速度不确定度（m/s，= |x|·σ_r），无 σ 时为 nil。
    public var approachSigma: Double?
    public var position: Vec2
}

public enum BerthDegradation: Sendable, Equatable {
    case noHeading          // 无法放置船体：无结果
    case noROT              // 只有天线处单一横移速度，各点同值
    case fastTurn           // ±127：快速转向无定量，停用预测与逐点速度差
}

public struct BerthResult: Sendable, Equatable {
    public var lineID: String
    public var points: [KeyPointResult]
    public var controlling: KeyPointResult           // 靠拢最紧迫的点（距离 / 速度综合）
    public var angleDeg: Double                      // 艏向与线段锐角 0–90
    public var longitudinalSpeed: Double             // 天线速度沿线段方向分量（m/s，沿线段前进方向为正）
    public var degradation: BerthDegradation?
    public var precision: BerthPrecision
    public var alert: BerthAlert
    public var crossed: Bool
}

public struct BerthAlertConfig: Sendable, Equatable {
    /// 允许靠拢速度随距离线性放宽：limit(d) = clamp(base + slope·d, base, cap)。
    /// 默认值为保守初值（理由：近岸 10 m 内 0.1 m/s 量级、远处放宽到 0.5 m/s）；待 M1.5 实录与引航员反馈标定。
    public var baseLimit = 0.10, slope = 0.004, cap = 0.50
    public var cautionFraction = 0.7
    public init() {}
    public func limit(at d: Double) -> Double { max(baseLimit, min(cap, baseLimit + slope * max(0, d))) }
}

public enum Berthing {
    /// 六个关键点在船体系（x 向前、y 向右舷）相对天线的位置：船首、船尾及距首尾 15% 的四个肩点。
    public static func bodyPoints(_ d: ShipDimensions) -> [(KeyPointID, Double, Double)] {
        let xb = d.toBow - 0.15 * d.length, xs = -d.toStern + 0.15 * d.length
        return [(.bow, d.toBow, 0), (.stern, -d.toStern, 0),
                (.bowPort, xb, -d.toPort), (.bowStarboard, xb, d.toStarboard),
                (.sternPort, xs, -d.toPort), (.sternStarboard, xs, d.toStarboard)]
    }

    public static func evaluate(_ inp: BerthInput, line: BerthLine, config: BerthAlertConfig = BerthAlertConfig()) -> BerthResult? {
        guard let hdg = inp.headingDeg else { return nil }
        let frame = LocalFrame(lat0: inp.lat, lon0: inp.lon)
        let psi = hdg * .pi / 180, s = sin(psi), c = cos(psi)

        // 天线速度（船体系）
        let sog = inp.sogKnots * Units.mpsPerKnot, rel = (inp.cogDeg - hdg) * .pi / 180
        let u = sog * cos(rel), v = sog * sin(rel)
        var r = 0.0
        var degr: BerthDegradation?
        switch inp.rot {
        case .degPerMin(let d)?: r = d * .pi / 10800
        case .fastTurn?: degr = .fastTurn
        case nil: degr = .noROT
        }
        let sigmaR = inp.rotSigmaDegPerMin.map { $0 * .pi / 10800 }

        var out: [KeyPointResult] = []
        var dir = Vec2(0, 1), lineHitOK = false
        for (id, x, y) in bodyPoints(inp.dims) {
            let pos = Vec2(x * s + y * c, x * c - y * s)
            guard let sd = line.signedDistance(from: pos, in: frame) else { continue }
            lineHitOK = true
            let (uP, vP) = ShipVectors.pointVelocity(u: u, v: v, r: r, x: x, y: y)
            let ve = uP * s + vP * c, vn = uP * c - vP * s
            out.append(KeyPointResult(id: id, distance: sd.d, approachSpeed: -(Vec2(ve, vn).dot(sd.normal)),
                                      approachSigma: sigmaR.map { abs(x) * $0 }, position: pos))
            if id == .bow { dir = sd.dir }
        }
        guard lineHitOK, !out.isEmpty else { return nil }

        // 夹角：艏向与线段方向的锐角
        let h = Vec2(s, c)
        let cosA = min(1, abs(h.dot(dir)))
        let angle = acos(cosA) * 180 / .pi
        // 天线速度沿线段分量
        let antE = u * s + v * c, antN = u * c - v * s
        let lon = Vec2(antE, antN).dot(h.dot(dir) >= 0 ? dir : dir * -1)   // 与绘线方向无关：正 = 沿艏向一侧（审 P04）

        // 告警：越线最严重；否则按速度限值比较
        var alert = BerthAlert.ok
        var worst = out[0], worstScore = -Double.infinity
        for k in out {
            let lim = config.limit(at: k.distance)
            let a = pointAlert(k, config: config)
            alert = max(alert, a)
            let score = k.distance < 0 ? 1e6 - k.distance : k.approachSpeed / lim
            if score > worstScore { worstScore = score; worst = k }
        }
        return BerthResult(lineID: line.id, points: out, controlling: worst, angleDeg: angle, longitudinalSpeed: lon,
                           degradation: degr, precision: inp.precision, alert: alert, crossed: out.contains { $0.distance < 0 })
    }

    /// 单个关键点的告警等级。
    public static func pointAlert(_ k: KeyPointResult, config: BerthAlertConfig = BerthAlertConfig()) -> BerthAlert {
        let lim = config.limit(at: k.distance)
        if k.distance < 0 || k.approachSpeed > lim { return .danger }
        return k.approachSpeed > lim * config.cautionFraction ? .caution : .ok
    }

    /// 最小有符号距离最近的泊位线（SIDE 优先对象由调用方选）。
    public static func nearestLine(_ lines: [BerthLine], lat: Double, lon: Double) -> BerthLine? {
        let f = LocalFrame(lat0: lat, lon0: lon)
        return lines.min { a, b in
            abs(a.signedDistance(from: Vec2(0, 0), in: f)?.d ?? .infinity) < abs(b.signedDistance(from: Vec2(0, 0), in: f)?.d ?? .infinity)
        }
    }

    // MARK: 轮廓预测

    /// 恒 (u, v, r) 船体系解析圆弧：返回 t 秒后船体四角（ENU，相对当前天线）。`.fastTurn` / 无 ROT 时 r = 0。
    public static func predictHull(_ inp: BerthInput, after t: Double) -> [Vec2] {
        guard let hdg = inp.headingDeg else { return [] }
        let psi = hdg * .pi / 180
        let sog = inp.sogKnots * Units.mpsPerKnot, rel = (inp.cogDeg - hdg) * .pi / 180
        let u = sog * cos(rel), v = sog * sin(rel)
        var r = 0.0
        if case .degPerMin(let d)? = inp.rot { r = d * .pi / 10800 }
        let e: Double, n: Double
        if abs(r) < 1e-9 {
            e = (u * sin(psi) + v * cos(psi)) * t; n = (u * cos(psi) - v * sin(psi)) * t
        } else {
            let p1 = psi + r * t
            e = (u * (cos(psi) - cos(p1)) + v * (sin(p1) - sin(psi))) / r
            n = (u * (sin(p1) - sin(psi)) - v * (cos(psi) - cos(p1))) / r
        }
        return ShipGeometry.hull(ref: Vec2(e, n), headingDeg: (psi + r * t) * 180 / .pi, dims: inp.dims)
    }
}
