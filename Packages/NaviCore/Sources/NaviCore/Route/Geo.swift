import Foundation

/// 球面大圆几何（R = 6 371 008.8 m 平均半径）。航线尺度下足够；靠泊的百米级用 `LocalFrame`。
public enum Geo {
    public static let earthRadius = 6_371_008.8
    private static let rad = Double.pi / 180

    public static func distanceMeters(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
        let p1 = la1 * rad, p2 = la2 * rad, dp = (la2 - la1) * rad, dl = (lo2 - lo1) * rad
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * earthRadius * atan2(a.squareRoot(), max(0, 1 - a).squareRoot())
    }

    /// 初始真方位（0–360°）。
    public static func bearing(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
        let p1 = la1 * rad, p2 = la2 * rad, dl = (lo2 - lo1) * rad
        let y = sin(dl) * cos(p2), x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        let b = atan2(y, x) / rad
        return b < 0 ? b + 360 : b
    }

    /// 点到大圆航段起点方向的偏离（m，向右舷为正）与沿航段距离（m，自起点算）。
    public static func crossAlong(from a: (lat: Double, lon: Double), to b: (lat: Double, lon: Double),
                                  point p: (lat: Double, lon: Double)) -> (xte: Double, along: Double) {
        let d13 = distanceMeters(a.lat, a.lon, p.lat, p.lon) / earthRadius
        let t13 = bearing(a.lat, a.lon, p.lat, p.lon) * rad, t12 = bearing(a.lat, a.lon, b.lat, b.lon) * rad
        let xt = asin(max(-1, min(1, sin(d13) * sin(t13 - t12))))
        let at = acos(max(-1, min(1, cos(d13) / max(1e-12, cos(xt)))))
        let sign: Double = cos(t13 - t12) >= 0 ? 1 : -1
        return (xt * earthRadius, sign * at * earthRadius)
    }
}
