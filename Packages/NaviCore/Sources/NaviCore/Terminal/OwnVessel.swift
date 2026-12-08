import Foundation

/// 本船自动识别：终端自带 AIS 接收、收不到 VDO 时，从 AIS 目标里找「0.25 nm 内、航向相近、非引航船 / 拖轮 / 游艇」的船，提示用户确认。
public enum OwnVesselFinder {
    public static let radiusMeters = 0.25 * 1852
    /// 引航船 50、拖轮 52、帆船 36、游艇 37、拖带 31 / 32。
    static let excluded: Set<Int> = [31, 32, 36, 37, 50, 52]

    public static func candidate(ownLat: Double, ownLon: Double, ownHeadingDeg: Double, targets: [AISTarget],
                                 now: Double, maxAge: Double = 60, maxHeadingDiff: Double = 30) -> AISTarget? {
        candidate(ownLat: ownLat, ownLon: ownLon, ownHeadingDeg: ownHeadingDeg, ownSogKnots: nil, ownCogDeg: nil,
                  targets: targets, now: now, maxAge: maxAge, maxHeadingDiff: maxHeadingDiff)
    }

    /// 增强版同船候选识别：支持航行态（≤ 250 m + 速度矢量差 ≤ 1.5 kn）与靠泊低速态（≤ 60 m 唯一大型商船）。
    public static func candidate(ownLat: Double, ownLon: Double, ownHeadingDeg: Double?, ownSogKnots: Double?, ownCogDeg: Double?,
                                 targets: [AISTarget], now: Double, maxAge: Double = 60, maxHeadingDiff: Double = 25) -> AISTarget? {
        let moving = (ownSogKnots ?? 0) >= 1.0
        let limitMeters = moving ? 250.0 : 60.0
        var best: (AISTarget, Double)?
        var mooredCandidates: [(AISTarget, Double)] = []
        for t in targets {
            guard let la = t.lat, let lo = t.lon, now - t.lastSeen <= maxAge else { continue }
            if let ty = t.shipType, excluded.contains(ty) { continue }
            let dist = distance(ownLat, ownLon, la, lo)
            guard dist <= limitMeters else { continue }
            if let oh = ownHeadingDeg, let th = t.headingDeg ?? t.cogDeg {
                var d = abs(th - oh).truncatingRemainder(dividingBy: 360); if d > 180 { d = 360 - d }
                guard d <= maxHeadingDiff else { continue }
            } else if moving {
                guard let oc = ownCogDeg, let tc = t.cogDeg else { continue }
                var d = abs(tc - oc).truncatingRemainder(dividingBy: 360); if d > 180 { d = 360 - d }
                guard d <= maxHeadingDiff else { continue }
            }
            if moving, let os = ownSogKnots, let ts = t.sogKnots, let oc = ownCogDeg, let tc = t.cogDeg {
                let r1 = oc * .pi / 180, r2 = tc * .pi / 180
                let dvx = os * sin(r1) - ts * sin(r2)
                let dvy = os * cos(r1) - ts * cos(r2)
                guard (dvx * dvx + dvy * dvy).squareRoot() <= 1.5 else { continue }
            }
            if !moving {
                if let len = t.dims?.length, len < 40 { continue }
                mooredCandidates.append((t, dist))
            }
            if best == nil || dist < best!.1 { best = (t, dist) }
        }
        if !moving && ownHeadingDeg == nil && mooredCandidates.count > 1 { return nil }
        return best?.0
    }

    static func distance(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
        let r = 6_371_000.0, rad = Double.pi / 180
        let dy = (la2 - la1) * rad * r, dx = (lo2 - lo1) * rad * r * cos((la1 + la2) / 2 * rad)
        return (dx * dx + dy * dy).squareRoot()
    }
}
