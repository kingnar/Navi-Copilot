import Foundation

public struct Vec2: Sendable, Equatable {
    public var e: Double, n: Double
    public init(_ e: Double, _ n: Double) { self.e = e; self.n = n }
    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.e + b.e, a.n + b.n) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.e - b.e, a.n - b.n) }
    public static func * (a: Vec2, k: Double) -> Vec2 { Vec2(a.e * k, a.n * k) }
    public func dot(_ b: Vec2) -> Double { e * b.e + n * b.n }
    public var length: Double { (e * e + n * n).squareRoot() }
}

/// 以某点为原点的局部东北坐标（WGS-84 近似）。几十海里内误差可忽略；靠泊几百米尺度远小于 1 cm 量级的投影误差。
public struct LocalFrame: Sendable {
    public let lat0: Double, lon0: Double
    private let mPerDegLat: Double, mPerDegLon: Double

    public init(lat0: Double, lon0: Double) {
        self.lat0 = lat0; self.lon0 = lon0
        let p = lat0 * .pi / 180
        mPerDegLat = 111_132.954 - 559.822 * cos(2 * p) + 1.175 * cos(4 * p)
        mPerDegLon = 111_412.84 * cos(p) - 93.5 * cos(3 * p)
    }
    public func toENU(lat: Double, lon: Double) -> Vec2 { Vec2((lon - lon0) * mPerDegLon, (lat - lat0) * mPerDegLat) }
    public func toLatLon(_ v: Vec2) -> (lat: Double, lon: Double) { (lat0 + v.n / mPerDegLat, lon0 + v.e / mPerDegLon) }
}

public enum Units {
    public static let metresPerNauticalMile = 1852.0
    public static let mpsPerKnot = 1852.0 / 3600.0
    public static func knotsToMps(_ k: Double) -> Double { k * mpsPerKnot }
}

/// 船体尺寸：AIS 类型 5 的 A/B/C/D，相对报告位置（天线）。
public struct ShipDimensions: Sendable, Equatable, Codable {
    public var toBow: Double, toStern: Double, toPort: Double, toStarboard: Double
    public init(toBow: Double, toStern: Double, toPort: Double, toStarboard: Double) {
        self.toBow = toBow; self.toStern = toStern; self.toPort = toPort; self.toStarboard = toStarboard
    }
    public var length: Double { toBow + toStern }
    public var beam: Double { toPort + toStarboard }
    public var isValid: Bool { length > 0 && beam > 0 }
}

public enum ShipGeometry {
    /// 船体矩形四角（ENU，相对报告位置 `ref`），`headingDeg` 为真艏向。
    public static func hull(ref: Vec2, headingDeg: Double, dims: ShipDimensions) -> [Vec2] {
        let psi = headingDeg * .pi / 180
        let s = sin(psi), c = cos(psi)
        let corners: [(Double, Double)] = [(dims.toBow, -dims.toPort), (dims.toBow, dims.toStarboard),
                                           (-dims.toStern, dims.toStarboard), (-dims.toStern, -dims.toPort)]
        return corners.map { x, y in ref + Vec2(x * s + y * c, x * c - y * s) }
    }

    /// 两个凸多边形的最小距离；相交或包含返回 0。
    public static func distance(_ a: [Vec2], _ b: [Vec2]) -> Double {
        guard a.count >= 3, b.count >= 3 else { return .infinity }
        if intersects(a, b) || contains(a, b[0]) || contains(b, a[0]) { return 0 }
        var best = Double.infinity
        for i in 0..<a.count { for j in 0..<b.count {
            let a1 = a[i], a2 = a[(i + 1) % a.count], b1 = b[j], b2 = b[(j + 1) % b.count]
            best = min(best, pointSegment(a1, b1, b2), pointSegment(a2, b1, b2), pointSegment(b1, a1, a2), pointSegment(b2, a1, a2))
        } }
        return best
    }

    public static func pointSegment(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        let ab = b - a
        let l2 = ab.dot(ab)
        if l2 == 0 { return (p - a).length }
        let t = max(0, min(1, (p - a).dot(ab) / l2))
        return (p - (a + ab * t)).length
    }

    private static func cross(_ o: Vec2, _ a: Vec2, _ b: Vec2) -> Double { (a.e - o.e) * (b.n - o.n) - (a.n - o.n) * (b.e - o.e) }

    private static func segmentsCross(_ p1: Vec2, _ p2: Vec2, _ q1: Vec2, _ q2: Vec2) -> Bool {
        let d1 = cross(q1, q2, p1), d2 = cross(q1, q2, p2), d3 = cross(p1, p2, q1), d4 = cross(p1, p2, q2)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }

    private static func intersects(_ a: [Vec2], _ b: [Vec2]) -> Bool {
        for i in 0..<a.count { for j in 0..<b.count
            where segmentsCross(a[i], a[(i + 1) % a.count], b[j], b[(j + 1) % b.count]) { return true } }
        return false
    }

    /// 点是否在凸多边形内（任一绕向）。
    static func contains(_ poly: [Vec2], _ p: Vec2) -> Bool {
        var pos = false, neg = false
        for i in 0..<poly.count {
            let c = cross(poly[i], poly[(i + 1) % poly.count], p)
            if c > 0 { pos = true } else if c < 0 { neg = true }
            if pos && neg { return false }
        }
        return true
    }
}
