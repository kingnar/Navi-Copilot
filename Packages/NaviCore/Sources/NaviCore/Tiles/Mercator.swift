import Foundation

/// 球面（EPSG:3857）与椭球（EPSG:3395）墨卡托纵坐标换算，供栅格重投影使用。
public enum Mercator {
    public static let a = 6_378_137.0
    /// WGS84 第一偏心率。
    public static let e = (0.006_694_379_990_14).squareRoot()

    public static func y3857(latDeg: Double) -> Double { a * log(tan(.pi / 4 + latDeg * .pi / 360)) }

    public static func y3395(latDeg: Double) -> Double {
        let p = latDeg * .pi / 180, s = sin(p)
        return a * log(tan(.pi / 4 + p / 2) * pow((1 - e * s) / (1 + e * s), e / 2))
    }

    /// 3857 纵坐标 → 纬度（解析）。
    public static func lat(fromY3857 y: Double) -> Double { (2 * atan(exp(y / a)) - .pi / 2) * 180 / .pi }

    /// 3395 纵坐标 → 纬度（不动点迭代，收敛到 1e-12 rad）。
    public static func lat(fromY3395 y: Double) -> Double {
        var p = 2 * atan(exp(y / a)) - .pi / 2
        for _ in 0..<20 {
            let s = sin(p)
            let n = 2 * atan(exp(y / a) * pow((1 + e * s) / (1 - e * s), e / 2)) - .pi / 2
            if abs(n - p) < 1e-12 { p = n; break }
            p = n
        }
        return p * 180 / .pi
    }

    /// 把 3395 数据误当 3857 显示时，在给定纬度处的南向偏移（米，按子午线弧长近似 1′ = 1852 m）。
    public static func misreadOffsetNM(latDeg: Double) -> Double {
        (latDeg - lat(fromY3857: y3395(latDeg: latDeg))) * 60
    }
}
