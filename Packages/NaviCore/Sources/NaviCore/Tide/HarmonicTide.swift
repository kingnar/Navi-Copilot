import Foundation

/// 调和常数站点（37 座中国沿海港口）。数据来自本人 weather-briefing 项目的 `harmonic_constituents.json`（见 THIRD_PARTY_NOTICES）。
public struct TideStation: Sendable, Equatable, Identifiable, Codable {
    public var id: String { portCode }
    public let portCode: String
    public let portName: String
    public let aliases: [String]?
    public let coordinate: String?
    public let lat: Double?
    public let lon: Double?
    public let timezoneOffsetMin: Int?
    /// 潮高基准面说明，形如「在平均海面下167cm」。预报潮高相对此基准面。
    public let benchmark: String?
    public let mslCm: Double
    public let constituents: [String: [Double]]
    public let fitRmseCm: Double?

    enum CodingKeys: String, CodingKey {
        case portCode = "port_code", portName = "port_name", aliases, coordinate, lat, lon
        case timezoneOffsetMin = "timezone_offset_min", benchmark, mslCm = "msl_cm", constituents, fitRmseCm = "fit_rmse_cm"
    }

    /// 站位：优先 lat/lon，缺则解析「38°52′N121°41′E」形式的 coordinate。
    public var position: (lat: Double, lon: Double)? {
        if let lat, let lon { return (lat, lon) }
        guard let c = coordinate else { return nil }
        let nums = c.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
        guard nums.count >= 4 else { return nil }
        let isS = c.contains("S"), isW = c.contains("W")
        let la = nums[0] + nums[1] / 60, lo = nums[2] + nums[3] / 60
        return (isS ? -la : la, isW ? -lo : lo)
    }
}

public enum TideError: Error, Equatable { case resourceMissing, decodeFailed }

public enum TideDatabase {
    private struct Envelope: Decodable { let stations: [TideStation] }

    /// 解码调和常数 JSON。
    public static func decode(_ data: Data) throws -> [TideStation] {
        do { return try JSONDecoder().decode(Envelope.self, from: data).stations } catch { throw TideError.decodeFailed }
    }

    /// 内置 37 站。资源缺失时显式报错（不静默返回空表）。
    public static func bundled() throws -> [TideStation] {
        guard let url = Bundle.module.url(forResource: "harmonic_constituents", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { throw TideError.resourceMissing }
        return try decode(data)
    }

    /// 离给定位置最近的站（海里）；超出 `maxNm` 返回 nil（站点调和常数只对附近水域有意义）。
    public static func nearest(to lat: Double, _ lon: Double, in stations: [TideStation], maxNm: Double = 65) -> (TideStation, Double)? {
        var best: (TideStation, Double)?
        for s in stations {
            guard let p = s.position else { continue }
            let d = Geo.distanceMeters(lat, lon, p.lat, p.lon) / 1852
            if best == nil || d < best!.1 { best = (s, d) }
        }
        if let b = best, b.1 <= maxNm { return b }
        return nil
    }
}

/// 调和合成。算法与 weather-briefing 的 `HarmonicTideEngine` 一致（Schureman 平衡相角，历元取 2000-01-01 00:00 UTC（Unix 946684800，与数据自洽；并非天文学的 J2000.0 TT 12:00） + 交点因子），
/// 仅移植连续函数 `predictAstronomicalTideCm`；不含其逐时线性插值。
public enum HarmonicTide {
    private static let j2000Unix = 946_684_800.0
    private static func posMod(_ x: Double, _ m: Double) -> Double { let r = x.truncatingRemainder(dividingBy: m); return r < 0 ? r + m : r }

    static func astroArgs(unixSec: Double) -> [String: (f: Double, v: Double)] {
        let tHours = (unixSec - j2000Unix) / 3600.0
        let d = tHours / 24.0
        let s = posMod(218.3165 + 13.17639648 * d, 360.0)
        let h = posMod(280.4665 + 0.98564736 * d, 360.0)
        let p = posMod(83.3532 + 0.11140353 * d, 360.0)
        let N = posMod(125.0445 - 0.05295377 * d, 360.0)
        let T = posMod(posMod(tHours, 24.0) * 15.0 + 180.0, 360.0)
        let nr = N * .pi / 180.0, n2r = 2.0 * nr
        let fM2 = 1.000 - 0.037 * cos(nr), uM2 = -2.1 * sin(nr)
        let fK2 = 1.024 + 0.286 * cos(nr) + 0.008 * cos(n2r), uK2 = -17.7 * sin(nr) + 0.7 * sin(n2r)
        let fK1 = 1.006 + 0.115 * cos(nr) - 0.009 * cos(n2r), uK1 = -8.9 * sin(nr) + 0.7 * sin(n2r)
        let fO1 = 1.009 + 0.187 * cos(nr) - 0.015 * cos(n2r), uO1 = 10.8 * sin(nr) - 1.3 * sin(n2r)
        let vM2 = posMod(2.0 * T - 2.0 * s + 2.0 * h + uM2, 360.0)
        let vS2 = posMod(2.0 * T, 360.0)
        let vN2 = posMod(2.0 * T - 3.0 * s + 2.0 * h + p + uM2, 360.0)
        let vK2 = posMod(2.0 * T + 2.0 * h + uK2, 360.0)
        let vK1 = posMod(T + h + 90.0 + uK1, 360.0)
        let vO1 = posMod(T - 2.0 * s + h - 90.0 + uO1, 360.0)
        let vP1 = posMod(T - h - 90.0, 360.0)
        let vQ1 = posMod(T - 3.0 * s + h + p - 90.0 + uO1, 360.0)
        return ["M2": (fM2, vM2), "S2": (1.0, vS2), "N2": (fM2, vN2), "K2": (fK2, vK2), "K1": (fK1, vK1), "O1": (fO1, vO1),
                "P1": (1.0, vP1), "Q1": (fO1, vQ1), "M4": (fM2 * fM2, posMod(2.0 * vM2, 360.0)), "MS4": (fM2, posMod(vM2 + vS2, 360.0))]
    }

    /// 天文潮高（cm，相对该站潮高基准面），四舍五入到 0.1 cm（与原引擎输出一致）。
    public static func predictCm(_ st: TideStation, unixSec: Double) -> Double {
        let ag = astroArgs(unixSec: unixSec)
        var total = st.mslCm
        for (name, pair) in st.constituents where pair.count >= 2 {
            if let (f, v) = ag[name] { total += f * pair[0] * cos((v - pair[1]) * .pi / 180.0) }
        }
        return (total * 10.0).rounded() / 10.0
    }

    public struct Extreme: Sendable, Equatable { public var unixSec: Double; public var heightCm: Double; public var isHigh: Bool }

    /// 区间内高低潮（6 分钟粗扫 + 抛物线细化），只有这个分辨率意味着时间精度约 ±数分钟。
    public static func extremes(_ st: TideStation, from t0: Double, to t1: Double) -> [Extreme] {
        let step = 360.0
        var out: [Extreme] = []
        var prev = predictCm(st, unixSec: t0 - step), cur = predictCm(st, unixSec: t0)
        var t = t0
        while t <= t1 {
            let next = predictCm(st, unixSec: t + step)
            let isMax = cur >= prev && cur > next, isMin = cur <= prev && cur < next
            if isMax || isMin {
                let denom = prev - 2 * cur + next
                let delta = abs(denom) > 1e-9 ? max(-0.5, min(0.5, 0.5 * (prev - next) / denom)) : 0
                let te = t + delta * step
                if let last = out.last, te - last.unixSec < 4300 { /* 与上一极值太近，视为平台噪声 */ }
                else { out.append(Extreme(unixSec: te, heightCm: predictCm(st, unixSec: te), isHigh: isMax)) }
            }
            prev = cur; cur = next; t += step
        }
        return out
    }
}
