import Foundation

/// 本船自动识别：终端自带 AIS 接收、收不到 VDO 时，从 AIS 目标里找「0.25 nm 内、航向相近、非引航船 / 拖轮 / 游艇」的船，提示用户确认。
public enum OwnVesselFinder {
    public static let radiusMeters = 0.25 * 1852
    /// 引航船 50、拖轮 52、帆船 36、游艇 37、拖带 31 / 32。
    static let excluded: Set<Int> = [31, 32, 36, 37, 50, 52]

    public static func candidate(ownLat: Double, ownLon: Double, ownHeadingDeg: Double, targets: [AISTarget],
                                 now: Double, maxAge: Double = 60, maxHeadingDiff: Double = 30) -> AISTarget? {
        var best: (AISTarget, Double)?
        for t in targets {
            guard let la = t.lat, let lo = t.lon, now - t.lastSeen <= maxAge else { continue }
            if let ty = t.shipType, excluded.contains(ty) { continue }
            guard let th = t.headingDeg ?? t.cogDeg else { continue }
            var d = abs(th - ownHeadingDeg).truncatingRemainder(dividingBy: 360); if d > 180 { d = 360 - d }
            guard d <= maxHeadingDiff else { continue }
            let dist = distance(ownLat, ownLon, la, lo)
            guard dist <= radiusMeters else { continue }
            if best == nil || dist < best!.1 { best = (t, dist) }
        }
        return best?.0
    }

    static func distance(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
        let r = 6_371_000.0, rad = Double.pi / 180
        let dy = (la2 - la1) * rad * r, dx = (lo2 - lo1) * rad * r * cos((la1 + la2) / 2 * rad)
        return (dx * dx + dy * dy).squareRoot()
    }
}
