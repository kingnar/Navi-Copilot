import Foundation

public struct GeoPoint: Codable, Sendable, Equatable {
    public var lat: Double, lon: Double
    public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
}

/// 泊位线类型：SIDE = 沿舷靠泊线；END = 艏前 / 艉后限制线。
public enum BerthLineKind: String, Codable, Sendable { case side, end }

/// 泊位线：折线 + 建线时固定的「水域侧」。
/// `waterSide` 取 +1：水域在折线前进方向的左侧；−1：右侧。之后不随任何点位改变（SPEC §2），可手动翻转。
public struct BerthLine: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var kind: BerthLineKind
    public var points: [GeoPoint]
    public var waterSide: Int

    public init(id: String = UUID().uuidString, name: String, kind: BerthLineKind = .side, points: [GeoPoint], waterSide: Int) {
        self.id = id; self.name = name; self.kind = kind; self.points = points; self.waterSide = waterSide >= 0 ? 1 : -1
    }

    /// 以「水域侧参考点」（通常是建线时的本船位置）确定水域侧。取离参考点最近的线段判定其所在侧。
    public static func make(name: String, kind: BerthLineKind = .side, points: [GeoPoint], waterPoint: GeoPoint) -> BerthLine? {
        guard points.count >= 2 else { return nil }
        let f = LocalFrame(lat0: points[0].lat, lon0: points[0].lon)
        let pts = points.map { f.toENU(lat: $0.lat, lon: $0.lon) }
        let w = f.toENU(lat: waterPoint.lat, lon: waterPoint.lon)
        guard let hit = nearest(pts, w) else { return nil }
        let left = Vec2(-hit.dir.n, hit.dir.e)                 // 前进方向左侧法线
        let side = (w - hit.q).dot(left) >= 0 ? 1 : -1
        return BerthLine(name: name, kind: kind, points: points, waterSide: side)
    }

    public mutating func flipWaterSide() { waterSide = -waterSide }

    // MARK: 几何

    struct Hit { var index: Int; var q: Vec2; var dir: Vec2; var dist: Double; var beyondEnd: Bool }

    /// 最近线段上的最近点与该线段单位方向；退化线段（长度 0）跳过。
    static func nearest(_ pts: [Vec2], _ p: Vec2) -> Hit? {
        var hits: [Hit] = []
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1], ab = b - a, l2 = ab.dot(ab)
            guard l2 > 1e-12 else { continue }
            let rawT = (p - a).dot(ab) / l2
            let t = max(0, min(1, rawT))
            let q = a + ab * t
            let d = (p - q).length
            let beyond = (i == 0 && rawT < 0) || (i == pts.count - 2 && rawT > 1)
            hits.append(Hit(index: i, q: q, dir: ab * (1 / l2.squareRoot()), dist: d, beyondEnd: beyond))
        }
        return hits.min(by: { $0.dist < $1.dist })
    }

    /// 在局部坐标系 `frame` 下求 P 的有符号距离（水域侧为正）、最近线段单位方向、水域侧单位法线，以及最近垂足点。
    public func signedDistance(from p: Vec2, in frame: LocalFrame) -> (d: Double, dir: Vec2, normal: Vec2, foot: Vec2)? {
        let pts = points.map { frame.toENU(lat: $0.lat, lon: $0.lon) }
        guard let h = Self.nearest(pts, p) else { return nil }
        var n = Vec2(-h.dir.n, h.dir.e) * Double(waterSide)
        let mag = h.dist
        if h.beyondEnd && mag > 1e-9 {
            // 端点外：距离取到端点的欧氏距离（恒正，不因跨过延长线而变号），法线取端点指向 P 的方向，使接近速度 = 距离缩短速率（审 P04）
            return (mag, h.dir, (p - h.q) * (1 / mag), h.q)
        }
        // 凹角处相邻两段距离几乎相等时，取两段法线的角平分向量以消除符号跳变
        for adjIdx in [h.index - 1, h.index + 1] where adjIdx >= 0 && adjIdx < pts.count - 1 {
            let a = pts[adjIdx], b = pts[adjIdx + 1], ab = b - a, l2 = ab.dot(ab)
            guard l2 > 1e-12 else { continue }
            let t = max(0, min(1, (p - a).dot(ab) / l2))
            let q2 = a + ab * t
            if abs((p - q2).length - mag) < 1e-3 {
                let d2 = ab * (1 / l2.squareRoot())
                let n2 = Vec2(-d2.n, d2.e) * Double(waterSide)
                let avg = n + n2
                if avg.length > 1e-6 { n = avg * (1 / avg.length) }
                break
            }
        }
        let sign = (p - h.q).dot(n) >= 0 ? 1.0 : -1.0
        return (sign * mag, h.dir, n, h.q)
    }
}
