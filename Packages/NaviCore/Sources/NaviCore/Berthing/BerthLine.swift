import Foundation

public struct GeoPoint: Codable, Sendable, Equatable {
    public var lat: Double, lon: Double
    public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
}

/// 泊位线类型：SIDE = 沿舷靠泊线；END = 艏前 / 艉后限制线；CENTERLINE = 船闸 / 航道中心线。
public enum BerthLineKind: String, Codable, Sendable { case side, end, centerline }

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

    // MARK: 导入与 STS 动态生成

    /// 从 GPX 航迹/航线导出文件还原泊位线（兼容 `BerthStore.gpx()` 及标准 GPX `<trk>`/`<rte>`）。
    public static func fromGPX(_ data: Data, waterPoint: GeoPoint? = nil) throws -> [BerthLine] {
        let routes = try RouteImporter.parse(data, fileName: "berths")
        return routes.compactMap { r -> BerthLine? in
            let pts = r.points.map { GeoPoint(lat: $0.lat, lon: $0.lon) }
            guard pts.count >= 2 else { return nil }
            let kind: BerthLineKind = r.name.localizedCaseInsensitiveContains("end") ? .end : (r.name.localizedCaseInsensitiveContains("center") ? .centerline : .side)
            if let wp = waterPoint {
                return BerthLine.make(name: r.name, kind: kind, points: pts, waterPoint: wp)
            }
            return BerthLine(name: r.name, kind: kind, points: pts, waterSide: 1)
        }
    }

    /// STS 动态泊位线不可用的原因（界面直接显示，不得悄悄回退到别的泊位线）。
    public enum STSIssue: Sendable, Equatable {
        case targetMissing
        case noPosition
        case positionStale(ageSeconds: Double)
        case noHeading
        case noDimensions

        public var message: String {
            switch self {
            case .targetMissing: "STS 目标不在 AIS 列表"
            case .noPosition: "STS 目标无位置"
            case .positionStale(let a): String(format: "STS 目标 AIS 位置已过期 %.0f s", a)
            case .noHeading: "STS 目标无可靠艏向（无真艏向且航速过低，COG 不可信）"
            case .noDimensions: "STS 目标缺少船舶尺寸"
            }
        }
    }

    public enum STSResult: Sendable, Equatable {
        case line(BerthLine)
        case issue(STSIssue)
    }

    /// STS 目标 AIS 位置的最长时龄（秒）。超过即视为过期，不再据其画泊位线（审核 S1-4）。
    public static let stsMaxPositionAgeSeconds = 30.0
    /// 无真艏向时，COG 仅在目标航速不低于此值（节）时才可当艏向代用。
    public static let stsMinCOGSpeedKnots = 2.0

    /// 根据选中 AIS 目标船生成 STS 动态并靠泊位线（沿着目标船邻接本船一侧从船尾延伸至船首，外延两端各 0.1 nm 方便对位）。
    /// `now` 与 `AISTargetStore` 入库时刻同一时基。艏向只用目标自报的真艏向；缺失时仅当 SOG ≥ 2 kn 才以 COG 代用。
    public static func sts(target: AISTarget, ownLat: Double, ownLon: Double, now: Double,
                           maxPositionAgeSeconds: Double = stsMaxPositionAgeSeconds,
                           minCOGSpeedKnots: Double = stsMinCOGSpeedKnots) -> STSResult {
        guard let tLat = target.lat, let tLon = target.lon, let at = target.lastPositionAt else { return .issue(.noPosition) }
        let age = now - at
        guard age >= -Freshness.futureTolerance, age <= maxPositionAgeSeconds else { return .issue(.positionStale(ageSeconds: age)) }
        let hdg: Double
        if let h = target.headingDeg { hdg = h }
        else if let c = target.cogDeg, (target.sogKnots ?? 0) >= minCOGSpeedKnots { hdg = c }
        else { return .issue(.noHeading) }
        guard let dims = target.dims, dims.isValid else { return .issue(.noDimensions) }
        let f = LocalFrame(lat0: tLat, lon0: tLon)
        let ownENU = f.toENU(lat: ownLat, lon: ownLon)
        let psi = hdg * .pi / 180
        let fwd = Vec2(sin(psi), cos(psi))
        let stbd = Vec2(sin(psi + .pi / 2), cos(psi + .pi / 2))
        // 判断本船在目标船右舷还是左舷
        let isOwnOnStbd = ownENU.dot(stbd) >= 0
        let sideOffset = isOwnOnStbd ? dims.toStarboard : -dims.toPort
        let ext = 185.2 // 两端外延 0.1 nm
        let pStern = fwd * (-(dims.toStern + ext)) + stbd * sideOffset
        let pBow = fwd * (dims.toBow + ext) + stbd * sideOffset
        let g1 = f.toLatLon(pStern), g2 = f.toLatLon(pBow)
        let label = "STS·\(target.name ?? String(target.mmsi))"
        guard let line = BerthLine.make(name: label, kind: .side,
                                        points: [GeoPoint(lat: g1.lat, lon: g1.lon), GeoPoint(lat: g2.lat, lon: g2.lon)],
                                        waterPoint: GeoPoint(lat: ownLat, lon: ownLon)) else { return .issue(.noDimensions) }
        return .line(line)
    }

    public static func fromSTS(target: AISTarget, ownLat: Double, ownLon: Double, now: Double) -> BerthLine? {
        if case .line(let l) = sts(target: target, ownLat: ownLat, ownLon: ownLon, now: now) { return l }
        return nil
    }
}
