import Foundation

public struct RouteProgress: Sendable, Equatable {
    /// 当前航段序号（0 = 第 1 与第 2 个点之间）。
    public var leg: Int
    public var nextWaypoint: Waypoint
    /// 偏离航线（m，向右舷为正）。
    public var xteMeters: Double
    /// 到下一航路点的距离（m）与总剩余（m）。
    public var distanceToNextMeters: Double
    public var remainingMeters: Double
    public var legBearingDeg: Double
    /// 按当前 SOG 估算的剩余时间（s）；SOG < 1 kn 时为 nil（不估算）。
    public var etaSeconds: Double?
    public var arrived: Bool
    /// 下一转向点 Wheel-Over Line 距离（m，正 = 尚未到达 WOL）；无转向角或航段过短时为 nil。
    public var distanceToWOLMeters: Double?
}

/// 航路点转向提前线（Wheel-Over Line）。
public struct WheelOverLine: Sendable, Equatable {
    public var waypointIndex: Int
    public var centerLat: Double
    public var centerLon: Double
    public var startLat: Double, startLon: Double
    public var endLat: Double, endLon: Double
    public var distanceBeforeWaypointMeters: Double
}

/// 激活航线的导航量。无状态：当前航段由调用方保存并按 `advancedLeg` 前进。
public enum RouteNav {
    /// 到达判定：距航路点 < 0.05 nm，或沿航段已越过终点（垂线过点）。
    public static let arrivalMeters = 0.05 * 1852

    /// 计算航线上所有满足条件的 Wheel-Over Line（转向角 ≥ 15° 且来向航段 ≥ 4·LOA；默认提前量为 `R·tan(Δθ/2) + F` 或 `1·LOA`）。
    public static func wheelOverLines(_ r: Route, shipLengthMeters: Double = 150, defaultRadiusNm: Double = 0.3) -> [WheelOverLine] {
        guard r.points.count >= 3 else { return [] }
        let loa = max(50, shipLengthMeters)
        var out: [WheelOverLine] = []
        for i in 1..<(r.points.count - 1) {
            let p0 = r.points[i - 1], p1 = r.points[i], p2 = r.points[i + 1]
            let legIn = Geo.distanceMeters(p0.lat, p0.lon, p1.lat, p1.lon)
            guard legIn >= 4 * loa else { continue }
            let brgIn = Geo.bearing(p0.lat, p0.lon, p1.lat, p1.lon)
            let brgOut = Geo.bearing(p1.lat, p1.lon, p2.lat, p2.lon)
            var dTheta = abs(brgOut - brgIn).truncatingRemainder(dividingBy: 360)
            if dTheta > 180 { dTheta = 360 - dTheta }
            guard dTheta >= 15, dTheta < 175 else { continue }
            let radiusM = max(loa, (p1.turnRadiusNm ?? defaultRadiusNm) * Units.metresPerNauticalMile)
            // WOL 提前量 = R·tan(Δθ/2) + 0.5·LOA（截断在来向航段 80% 内）
            let rawAdvance = radiusM * tan((dTheta * .pi / 180) / 2) + 0.5 * loa
            let advance = min(legIn * 0.8, max(loa, rawAdvance))
            let fr = LocalFrame(lat0: p1.lat, lon0: p1.lon)
            let inRad = brgIn * .pi / 180
            let backDir = Vec2(-sin(inRad), -cos(inRad))
            let perp = Vec2(-cos(inRad), sin(inRad))
            let center = backDir * advance
            let halfWidth = max(120, loa * 0.8)
            let cLL = fr.toLatLon(center)
            let sLL = fr.toLatLon(center - perp * halfWidth)
            let eLL = fr.toLatLon(center + perp * halfWidth)
            out.append(WheelOverLine(waypointIndex: i, centerLat: cLL.lat, centerLon: cLL.lon,
                                     startLat: sLL.lat, startLon: sLL.lon, endLat: eLL.lat, endLon: eLL.lon,
                                     distanceBeforeWaypointMeters: advance))
        }
        return out
    }

    public static func evaluate(_ r: Route, leg: Int, lat: Double, lon: Double, sogKnots: Double?, arrival: Double = arrivalMeters, shipLengthMeters: Double = 150) -> RouteProgress? {
        guard r.points.count >= 2, leg >= 0, leg < r.points.count - 1 else { return nil }
        let a = r.points[leg], b = r.points[leg + 1]
        let ca = crossAlong(a, b, lat, lon)
        let dNext = Geo.distanceMeters(lat, lon, b.lat, b.lon)
        var rest = dNext
        for i in (leg + 1)..<(r.points.count - 1) { rest += Geo.distanceMeters(r.points[i].lat, r.points[i].lon, r.points[i + 1].lat, r.points[i + 1].lon) }
        let eta: Double? = (sogKnots ?? 0) >= 1 ? rest / (sogKnots! * Units.mpsPerKnot) : nil
        let legLen = Geo.distanceMeters(a.lat, a.lon, b.lat, b.lon)
        let last = leg == r.points.count - 2
        let wols = wheelOverLines(r, shipLengthMeters: shipLengthMeters)
        let nextWol = wols.first { $0.waypointIndex == leg + 1 }
        let distToWol = nextWol.map { max(0, (legLen - $0.distanceBeforeWaypointMeters) - ca.along) }
        return RouteProgress(leg: leg, nextWaypoint: b, xteMeters: ca.xte, distanceToNextMeters: dNext, remainingMeters: rest,
                             legBearingDeg: Geo.bearing(a.lat, a.lon, b.lat, b.lon), etaSeconds: eta,
                             arrived: last && (dNext < arrival || ca.along >= legLen), distanceToWOLMeters: distToWol)
    }

    /// 到达当前航路点（或越过垂线）则前进一段；最后一段不前进。
    public static func advancedLeg(_ r: Route, leg: Int, lat: Double, lon: Double, arrival: Double = arrivalMeters) -> Int {
        guard leg < r.points.count - 2 else { return leg }
        let a = r.points[leg], b = r.points[leg + 1]
        let ca = crossAlong(a, b, lat, lon)
        let legLen = Geo.distanceMeters(a.lat, a.lon, b.lat, b.lon)
        if Geo.distanceMeters(lat, lon, b.lat, b.lon) < arrival || ca.along >= legLen { return leg + 1 }
        return leg
    }

    private static func crossAlong(_ a: Waypoint, _ b: Waypoint, _ lat: Double, _ lon: Double) -> (xte: Double, along: Double) {
        Geo.crossAlong(from: (a.lat, a.lon), to: (b.lat, b.lon), point: (lat, lon))
    }
}

/// XTE 告警：SOG ≥ 1 kn 才判定；越限后每 `repeatSeconds` 提示一次（参考 CaptMate 的 2 min，默认值）。
public struct XTEAlarm: Sendable {
    public var limitMeters = 0.05 * 1852
    public var minSogKnots = 1.0
    public var repeatSeconds = 120.0
    private var lastFired: Double?
    public init() {}
    public mutating func check(xteMeters: Double, sogKnots: Double?, at t: Double) -> Bool {
        guard (sogKnots ?? 0) >= minSogKnots, abs(xteMeters) > limitMeters else { lastFired = nil; return false }
        if let l = lastFired, t - l < repeatSeconds { return false }
        lastFired = t
        return true
    }
}
