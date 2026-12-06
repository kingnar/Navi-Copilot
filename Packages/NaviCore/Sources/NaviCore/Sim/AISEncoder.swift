import Foundation

/// 仅供场景发生器与演示使用的 AIS 编码器。**不是解码正确性的判据**：解码以第三方黄金样本为准（审 P11）。
public enum AISEncoder {
    struct BitWriter {
        var bits: [UInt8] = []
        mutating func uint(_ v: Int, _ n: Int) { for i in stride(from: n - 1, through: 0, by: -1) { bits.append(UInt8((v >> i) & 1)) } }
        mutating func sint(_ v: Int, _ n: Int) { uint(v < 0 ? v + (1 << n) : v, n) }
        func payload() -> (String, Int) {
            let fill = (6 - bits.count % 6) % 6
            let padded = bits + [UInt8](repeating: 0, count: fill)
            var s = ""
            for i in stride(from: 0, to: padded.count, by: 6) {
                var v = 0
                for j in 0..<6 { v = (v << 1) | Int(padded[i + j]) }
                s.unicodeScalars.append(UnicodeScalar(UInt8(v < 40 ? v + 48 : v + 56)))
            }
            return (s, fill)
        }
    }

    /// ROT（°/min）→ ROT_AIS（−126…126；超出取 ±126）。
    public static func rotAIS(degPerMin: Double?) -> Int {
        guard let r = degPerMin else { return -128 }
        let v = Int((4.733 * abs(r).squareRoot()).rounded())
        return min(126, v) * (r < 0 ? -1 : 1)
    }

    public static func position(type: Int = 1, mmsi: Int, lat: Double, lon: Double, sogKn: Double?, cog: Double?,
                                heading: Int?, rotAIS: Int, second: Int, navStatus: Int = 0) -> (payload: String, fill: Int) {
        var w = BitWriter()
        w.uint(type, 6); w.uint(0, 2); w.uint(mmsi, 30); w.uint(navStatus, 4); w.sint(rotAIS, 8)
        w.uint(sogKn.map { min(1022, Int(($0 * 10).rounded())) } ?? 1023, 10)
        w.uint(1, 1)
        w.sint(Int((lon * 600_000).rounded()), 28); w.sint(Int((lat * 600_000).rounded()), 27)
        w.uint(cog.map { Int(($0 * 10).rounded()) % 3600 } ?? 3600, 12)
        w.uint(heading ?? 511, 9); w.uint(second, 6)
        w.uint(0, 2); w.uint(0, 3); w.uint(0, 1); w.uint(0, 19)
        return w.payload()
    }

    public static func sentence(talkerType: String = "AIVDO", payload: String, fill: Int) -> String {
        NMEA.sentence(start: "!", body: "\(talkerType),1,1,,A,\(payload),\(fill)")
    }
}
