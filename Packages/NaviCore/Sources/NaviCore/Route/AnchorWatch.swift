import Foundation

/// 锚泊值班状态机：基于抛锚点（支持自船首外推水平出链长度）与走锚告警半径监测走锚。
public struct AnchorWatchConfig: Sendable, Codable, Equatable {
    public var active: Bool
    public var anchorLat: Double
    public var anchorLon: Double
    /// 水平出链长度（m，供摆动内圈参考）。
    public var scopeMeters: Double
    /// 船长 + 警戒裕度半径（m），船首/参考点越出此半径触发走锚告警。
    public var alarmRadiusMeters: Double
    public init(active: Bool = false, anchorLat: Double = 0, anchorLon: Double = 0, scopeMeters: Double = 80, alarmRadiusMeters: Double = 150) {
        self.active = active; self.anchorLat = anchorLat; self.anchorLon = anchorLon
        self.scopeMeters = scopeMeters; self.alarmRadiusMeters = alarmRadiusMeters
    }
}

public struct AnchorWatchStatus: Sendable, Equatable {
    public var distanceMeters: Double
    public var bearingToAnchorDeg: Double
    public var dragging: Bool
}

public enum AnchorWatch {
    /// 自当前参考天线沿艏向 `toBow + forwardOffsetMeters` 推算入泥抛锚点（对标 SEAiq AnchorHelp）。
    @available(*, deprecated, message: "艏向未知时会按 0° 推算；请用 dropPointIfHeadingKnown（审核 N-48）")
    public static func dropPoint(lat: Double, lon: Double, headingDeg: Double?, toBow: Double, forwardOffsetMeters: Double = 20) -> (lat: Double, lon: Double) {
        let h = (headingDeg ?? 0) * .pi / 180
        let dist = max(0, toBow) + max(0, forwardOffsetMeters)
        let enu = Vec2(dist * sin(h), dist * cos(h))
        let p = LocalFrame(lat0: lat, lon0: lon).toLatLon(enu)
        return (p.lat, p.lon)
    }

    static func dropPointUnchecked(lat: Double, lon: Double, headingDeg: Double, toBow: Double, forwardOffsetMeters: Double) -> (lat: Double, lon: Double) {
        let h = headingDeg * .pi / 180
        let dist = max(0, toBow) + max(0, forwardOffsetMeters)
        let p = LocalFrame(lat0: lat, lon0: lon).toLatLon(Vec2(dist * sin(h), dist * cos(h)))
        return (p.lat, p.lon)
    }

    /// 艏向未知时不推算抛锚点（按 0° 推算会把锚位放错方向）。
    public static func dropPointIfHeadingKnown(lat: Double, lon: Double, headingDeg: Double?, toBow: Double, forwardOffsetMeters: Double = 20) -> (lat: Double, lon: Double)? {
        guard let h = headingDeg else { return nil }
        return dropPointUnchecked(lat: lat, lon: lon, headingDeg: h, toBow: toBow, forwardOffsetMeters: forwardOffsetMeters)
    }

    public static func evaluate(config: AnchorWatchConfig, lat: Double, lon: Double) -> AnchorWatchStatus? {
        guard config.active else { return nil }
        let d = Geo.distanceMeters(lat, lon, config.anchorLat, config.anchorLon)
        let brg = Geo.bearing(lat, lon, config.anchorLat, config.anchorLon)
        return AnchorWatchStatus(distanceMeters: d, bearingToAnchorDeg: brg, dragging: d > config.alarmRadiusMeters)
    }
}
