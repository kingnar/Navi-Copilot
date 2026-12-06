import Foundation

public enum RiskLevel: Int, Sendable, Comparable {
    case receding = 0   // 灰：远离或无相对运动
    case safe = 1       // 绿：接近但安全
    case caution = 2    // 琥珀
    case danger = 3     // 红
    public static func < (a: RiskLevel, b: RiskLevel) -> Bool { a.rawValue < b.rawValue }
}

public struct MotionState: Sendable, Equatable {
    public var lat: Double, lon: Double
    public var sogKnots: Double
    public var cogDeg: Double
    public var headingDeg: Double?
    public var dims: ShipDimensions?
    public init(lat: Double, lon: Double, sogKnots: Double, cogDeg: Double, headingDeg: Double? = nil, dims: ShipDimensions? = nil) {
        self.lat = lat; self.lon = lon; self.sogKnots = sogKnots; self.cogDeg = cogDeg
        self.headingDeg = headingDeg; self.dims = dims
    }
}

public struct CPAResult: Sendable, Equatable {
    /// 采用的最近距离（米）：近距离时取船体轮廓距离。
    public var cpaMeters: Double
    /// 到最近点的时间（秒）；已越过最近点或无相对运动为 nil。
    public var tcpaSeconds: Double?
    public var rangeMeters: Double
    /// 是否使用了轮廓距离（近距离分支）。
    public var usedContour: Bool
    public var approaching: Bool { tcpaSeconds != nil }
}

public struct CPAConfig: Sendable {
    public var dangerCPA = 0.5 * Units.metresPerNauticalMile, dangerTCPA = 20.0 * 60
    public var cautionCPA = 1.0 * Units.metresPerNauticalMile, cautionTCPA = 30.0 * 60
    /// 小于此距离改用当前时刻的船体轮廓最近距离（v1 不做未来扫掠）。
    public var nearFieldMeters = 0.2 * Units.metresPerNauticalMile
    /// 缺尺寸时按点加的默认半径。
    public var defaultRadius = 15.0
    public init() {}
}

public enum CPA {
    public static func compute(own: MotionState, target: MotionState, config: CPAConfig = .init()) -> CPAResult {
        let f = LocalFrame(lat0: own.lat, lon0: own.lon)
        let pO = Vec2(0, 0), pT = f.toENU(lat: target.lat, lon: target.lon)
        let vO = velocity(own), vT = velocity(target)
        let r = pT - pO, v = vT - vO
        let range = r.length
        let v2 = v.dot(v)
        var tcpa: Double?
        var cpa = range
        if v2 > 1e-6 {
            let t = -r.dot(v) / v2
            if t > 0 { tcpa = t; cpa = (r + v * t).length }
        }
        var usedContour = false
        if range < config.nearFieldMeters {
            let contour = contourDistance(own: own, target: target, r: r, config: config)
            cpa = min(cpa, contour); usedContour = true
            if contour == 0 { cpa = 0 }
        }
        return CPAResult(cpaMeters: cpa, tcpaSeconds: tcpa, rangeMeters: range, usedContour: usedContour)
    }

    /// 缺艏向（511）→ SOG ≥ 1 kn 用 COG，否则按圆；缺尺寸 → 点加默认半径。
    static func shape(_ s: MotionState, ref: Vec2, config: CPAConfig) -> [Vec2]? {
        guard let d = s.dims, d.isValid else { return nil }
        let hdg: Double
        if let h = s.headingDeg { hdg = h } else if s.sogKnots >= 1 { hdg = s.cogDeg } else { return nil }
        return ShipGeometry.hull(ref: ref, headingDeg: hdg, dims: d)
    }

    static func contourDistance(own: MotionState, target: MotionState, r: Vec2, config: CPAConfig) -> Double {
        let a = shape(own, ref: Vec2(0, 0), config: config)
        let b = shape(target, ref: r, config: config)
        switch (a, b) {
        case let (pa?, pb?): return ShipGeometry.distance(pa, pb)
        case let (pa?, nil):  // 对方按圆
            return max(0, pointToPolygon(r, pa) - config.defaultRadius)
        case let (nil, pb?):
            return max(0, pointToPolygon(Vec2(0, 0), pb) - config.defaultRadius)
        default:
            return max(0, r.length - 2 * config.defaultRadius)
        }
    }

    static func pointToPolygon(_ p: Vec2, _ poly: [Vec2]) -> Double {
        if ShipGeometry.contains(poly, p) { return 0 }
        return (0..<poly.count).map { ShipGeometry.pointSegment(p, poly[$0], poly[($0 + 1) % poly.count]) }.min() ?? .infinity
    }

    static func velocity(_ s: MotionState) -> Vec2 {
        let v = Units.knotsToMps(s.sogKnots), c = s.cogDeg * .pi / 180
        return Vec2(v * sin(c), v * cos(c))
    }

    public static func level(_ r: CPAResult, config: CPAConfig = .init()) -> RiskLevel {
        if r.usedContour && r.cpaMeters <= 0 { return .danger }
        guard let t = r.tcpaSeconds else {
            // 无接近趋势：近距离内（已在近场且很近）仍提示注意，其余为远离
            return r.usedContour && r.cpaMeters < config.defaultRadius ? .caution : .receding
        }
        if r.cpaMeters < config.dangerCPA && t < config.dangerTCPA { return .danger }
        if r.cpaMeters < config.cautionCPA && t < config.cautionTCPA { return .caution }
        return .safe
    }
}
