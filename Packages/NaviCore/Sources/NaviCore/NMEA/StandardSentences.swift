import Foundation

/// 解码后的标准语句。无效（状态 V、质量 0、模式 N 等）一律返回 nil 字段或 `valid == false`，绝不用默认值填充。
public enum NMEAData: Equatable, Sendable {
    case gga(GGA)
    case rmc(RMC)
    case vtg(VTG)
    case hdt(HDT)
    case rot(ROTReading)
    case ths(THS)
    case gst(GST)
    case vhw(VHW)
    case gll(GLL)
    case hdg(HDG)
    case ssd(SSD)
    case vsd(VSD)
    case gns(GNS)
    case hdm(HDM)
    case dpt(DPT)
    case dbt(DBT)
    case mwv(MWV)
    case rsa(RSA)
    case zda(ZDA)
    case vbw(VBW)

    /// UTC 日期时间（IEC 61162-1 `$--ZDA`）：用于检测设备本机墙钟与 UTC 偏差。
    public struct ZDA: Equatable, Sendable {
        public var utc: String?
        public var day: Int?
        public var month: Int?
        public var year: Int?
        /// 对应 UTC 1970 秒戳（若年月日与 hhmmss 均有效）。
        public var unixSeconds: Double?
    }

    /// 双轴对水/对地纵横向速度（IEC 61162-1 `$--VBW`）：正 = 向前 / 向右舷，单位节（kn）。
    public struct VBW: Equatable, Sendable {
        public var waterLongKnots: Double?
        public var waterTransKnots: Double?
        public var waterValid: Bool
        public var groundLongKnots: Double?
        public var groundTransKnots: Double?
        public var groundValid: Bool
    }

    /// 船舶静态数据（IEC 61162-1 `$--SSD`）：AIS 对 `$ECAIQ,SSD` 的即时响应。
    public struct SSD: Equatable, Sendable {
        public var callsign: String?
        public var shipName: String?
        public var toBow: Double?
        public var toStern: Double?
        public var toPort: Double?
        public var toStarboard: Double?
        public var dteFlag: Int?
        public var sourceTalker: String?
        public var dims: ShipDimensions? {
            guard let a = toBow, let b = toStern, let c = toPort, let d = toStarboard, a + b > 0, c + d > 0 else { return nil }
            return ShipDimensions(toBow: a, toStern: b, toPort: c, toStarboard: d)
        }
    }

    /// 航次静态数据（IEC 61162-1 `$--VSD`）：AIS 对 `$ECAIQ,VSD` 的即时响应。
    public struct VSD: Equatable, Sendable {
        public var shipType: Int?
        public var draughtMetres: Double?
        public var persons: Int?
        public var destination: String?
        public var navStatus: Int?
    }

    /// 多星座 GNSS 定位数据（IEC 61162-1 `$--GNS`）：含 GPS/GLONASS/Galileo/BeiDou 联合 RTK 状态。
    public struct GNS: Equatable, Sendable {
        public var utc: String?
        public var latitude: Double?
        public var longitude: Double?
        public var modeIndicator: String
        public var satellites: Int?
        public var hdop: Double?
        public var altitude: Double?

        public var valid: Bool {
            latitude != nil && longitude != nil && modeIndicator.contains { "ADPRF".contains($0) }
        }
        public var qualityText: String {
            if modeIndicator.contains("R") { return "RTK 固定" }
            if modeIndicator.contains("F") { return "RTK 浮点" }
            if modeIndicator.contains("D") { return "差分" }
            if modeIndicator.contains("P") { return "精密" }
            if modeIndicator.contains("A") { return "单点" }
            if modeIndicator.contains("E") { return "推算" }
            return "无效"
        }
    }

    /// 磁艏向（`$--HDM`）。
    public struct HDM: Equatable, Sendable {
        public var magneticHeading: Double?
        public func headingTrue(variation: Double?) -> Double? {
            guard let mh = magneticHeading, let v = variation else { return nil }
            var t = (mh + v).truncatingRemainder(dividingBy: 360)
            if t < 0 { t += 360 }
            return t
        }
    }

    /// 测深仪水深（`$--DPT`）：depth + 换能器偏移（正=至水面，负=至龙骨）。
    public struct DPT: Equatable, Sendable {
        public var depthMeters: Double
        public var offsetMeters: Double?
    }

    /// 换能器下水深（`$--DBT`）。
    public struct DBT: Equatable, Sendable {
        public var depthMeters: Double?
    }

    /// 风速风向（`$--MWV`）：速度统一折算为节（kn）。
    public struct MWV: Equatable, Sendable {
        public var angleDeg: Double?
        public var isTrue: Bool
        public var speedKnots: Double?
        public var valid: Bool
    }

    /// 舵角（`$--RSA`）。
    public struct RSA: Equatable, Sendable {
        public var starboardOrSingleDeg: Double?
        public var portDeg: Double?
    }

    public struct GLL: Equatable, Sendable {
        public var latitude: Double?
        public var longitude: Double?
        public var utc: String?
        public var statusA: Bool
        public var mode: String?
        public var valid: Bool { statusA && latitude != nil && longitude != nil && NMEAFix.real(mode) }
    }

    public struct HDG: Equatable, Sendable {
        public var magneticHeading: Double?
        /// 自差（东为正，西为负）。
        public var deviation: Double?
        /// 磁偏角（东为正，西为负）。
        public var variation: Double?

        public func headingTrue(fallbackVariation: Double? = nil) -> Double? {
            guard let mh = magneticHeading, let v = variation ?? fallbackVariation else { return nil }
            var t = (mh + (deviation ?? 0) + v).truncatingRemainder(dividingBy: 360)
            if t < 0 { t += 360 }
            return t
        }

        /// 严格换算：仅当本句自带有效磁差（Variation）时才换算真艏向，绝不复用过期历史磁差（FMEA #5）。
        public var strictHeadingTrue: Double? {
            headingTrue(fallbackVariation: nil)
        }
    }

    /// 对水速度（计程仪）：只供显示，不进融合。
    public struct VHW: Equatable, Sendable {
        public var stwKnots: Double?
        public var headingTrue: Double?
    }

    /// 伪距误差统计：纬 / 经向 1σ（米）。双天线 PPU / RTK 接收机常用。
    public struct GST: Equatable, Sendable {
        public var rmsMeters: Double?
        public var latSigma: Double?
        public var lonSigma: Double?
    }

    public struct GGA: Equatable, Sendable {
        public var utc: String?
        public var latitude: Double?
        public var longitude: Double?
        /// 0 = 无效；1 GPS；2 DGPS；4 RTK 固定；5 RTK 浮点…
        public var quality: Int
        public var satellites: Int?
        public var hdop: Double?
        public var altitude: Double?
        /// 仅接受真实定位：1 单点 / 2 差分 / 4 RTK 固定 / 5 RTK 浮点；6 推算、7 手动、8 模拟等不进融合（审核 N-39）。
        public var valid: Bool { [1, 2, 4, 5].contains(quality) && latitude != nil && longitude != nil }
        /// 定位质量文字（IEC 61162-1）。
        public var qualityText: String {
            switch quality { case 0: "无效"; case 1: "单点"; case 2: "差分"; case 4: "RTK 固定"; case 5: "RTK 浮点"; case 6: "推算"; default: "质量 \(quality)" }
        }
    }
    public struct RMC: Equatable, Sendable {
        public var utc: String?
        public var date: String?
        public var statusA: Bool
        public var latitude: Double?
        public var longitude: Double?
        public var sogKnots: Double?
        public var cogTrue: Double?
        /// 磁偏角，东为正。
        public var magneticVariation: Double?
        public var mode: String?
        public var valid: Bool { statusA && latitude != nil && longitude != nil && NMEAFix.real(mode) }
    }
    public struct VTG: Equatable, Sendable {
        public var cogTrue: Double?
        public var cogMagnetic: Double?
        public var sogKnots: Double?
        public var mode: String?
        public var valid: Bool { NMEAFix.real(mode) && sogKnots != nil }
    }
    public struct HDT: Equatable, Sendable {
        public var headingTrue: Double?
    }
    public struct ROTReading: Equatable, Sendable {
        /// °/min，右转为正。
        public var degPerMin: Double?
        public var valid: Bool
    }
    public struct THS: Equatable, Sendable {
        public var headingTrue: Double?
        /// A 自主 / E 估算 / M 手动 / S 模拟 / V 无效
        public var mode: String?
        public var valid: Bool { headingTrue != nil && (mode == nil || mode == "A") }
    }
}

public enum NMEAStandardDecoder {
    /// 只解码支持的标准语句；其余返回 nil。
    public static func decode(_ s: NMEASentence) -> NMEAData? {
        guard !s.isProprietary, s.start == "$" else { return nil }
        let f = s.fields
        switch s.type {
        case "GGA":
            guard f.count >= 9, let q = Int(f[5]) else { return nil }
            return .gga(.init(utc: f[0].nonEmpty,
                              latitude: coord(f[1], f[2], degDigits: 2),
                              longitude: coord(f[3], f[4], degDigits: 3),
                              quality: q, satellites: Int(f[6]), hdop: Double(f[7]), altitude: Double(f[8])))
        case "RMC":
            guard f.count >= 9 else { return nil }
            let magVar: Double? = {
                guard f.count >= 11, let v = Double(f[9]), v.isFinite, f[10] == "E" || f[10] == "W" else { return nil }   // 方向缺失不猜（审核 N-43）
                return f[10] == "W" ? -v : v
            }()
            return .rmc(.init(utc: f[0].nonEmpty, date: f[8].nonEmpty, statusA: f[1] == "A",
                              latitude: coord(f[2], f[3], degDigits: 2),
                              longitude: coord(f[4], f[5], degDigits: 3),
                              sogKnots: nonNeg(f[6]), cogTrue: angle360(f[7]),
                              magneticVariation: magVar, mode: f.count >= 12 ? f[11].nonEmpty : nil))
        case "VTG":
            guard f.count >= 7 else { return nil }
            // 经典格式：cogT,T,cogM,M,sogKn,N,kmh,K[,mode]
            return .vtg(.init(cogTrue: angle360(f[0]), cogMagnetic: angle360(f[2]), sogKnots: nonNeg(f[4]),
                              mode: f.count >= 9 ? f[8].nonEmpty : nil))
        case "HDT":
            guard f.count >= 1 else { return nil }
            return .hdt(.init(headingTrue: angle360(f[0])))
        case "ROT":
            guard f.count >= 2 else { return nil }
            let rotVal = finite(f[0]).flatMap { abs($0) <= 720 ? $0 : nil }
            return .rot(.init(degPerMin: rotVal, valid: f[1] == "A" && rotVal != nil))
        case "THS":
            guard f.count >= 2 else { return nil }
            return .ths(.init(headingTrue: angle360(f[0]), mode: f[1].nonEmpty))
        case "VHW":
            guard f.count >= 5 else { return nil }
            return .vhw(.init(stwKnots: nonNeg(f[4]), headingTrue: angle360(f[0])))
        case "GST":
            guard f.count >= 8 else { return nil }
            return .gst(.init(rmsMeters: nonNeg(f[1]), latSigma: nonNeg(f[5]), lonSigma: nonNeg(f[6])))
        case "GLL":
            guard f.count >= 6 else { return nil }
            return .gll(.init(latitude: coord(f[0], f[1], degDigits: 2),
                              longitude: coord(f[2], f[3], degDigits: 3),
                              utc: f[4].nonEmpty, statusA: f[5] == "A",
                              mode: f.count >= 7 ? f[6].nonEmpty : nil))
        case "HDG":
            guard f.count >= 5 else { return nil }
            let dev: Double? = {
                guard let v = finite(f[1]), abs(v) <= 180 else { return nil }
                return f[2] == "W" ? -v : (f[2] == "E" ? v : nil)
            }()
            let magVar: Double? = {
                guard let v = finite(f[3]), abs(v) <= 180 else { return nil }
                return f[4] == "W" ? -v : (f[4] == "E" ? v : nil)
            }()
            return .hdg(.init(magneticHeading: angle360(f[0]), deviation: dev, variation: magVar))
        case "SSD":
            guard f.count >= 6 else { return nil }
            return .ssd(.init(
                callsign: cleanAISText(f[0]),
                shipName: cleanAISText(f[1]),
                toBow: Double(f[2]),
                toStern: Double(f[3]),
                toPort: Double(f[4]),
                toStarboard: Double(f[5]),
                dteFlag: f.count >= 7 ? Int(f[6]) : nil,
                sourceTalker: f.count >= 8 ? f[7].nonEmpty : nil
            ))
        case "VSD":
            guard f.count >= 4 else { return nil }
            let dr = Double(f[1]).flatMap { $0 > 0 ? $0 : nil }
            return .vsd(.init(
                shipType: Int(f[0]),
                draughtMetres: dr,
                persons: Int(f[2]),
                destination: cleanAISText(f[3]),
                navStatus: f.count >= 8 ? Int(f[7]) : nil
            ))
        case "GNS":
            guard f.count >= 7 else { return nil }
            return .gns(.init(
                utc: f[0].nonEmpty,
                latitude: coord(f[1], f[2], degDigits: 2),
                longitude: coord(f[3], f[4], degDigits: 3),
                modeIndicator: f[5],
                satellites: Int(f[6]),
                hdop: f.count >= 8 ? Double(f[7]) : nil,
                altitude: f.count >= 9 ? Double(f[8]) : nil
            ))
        case "HDM":
            guard f.count >= 1 else { return nil }
            return .hdm(.init(magneticHeading: angle360(f[0])))   // 非有限 / 越界 → nil（审核 C-13）
        case "DPT":
            guard f.count >= 1, let depth = nonNeg(f[0]) else { return nil }   // 负水深无物理意义，拒收（审核 C-13）
            return .dpt(.init(depthMeters: depth, offsetMeters: f.count >= 2 ? finite(f[1]) : nil))
        case "DBT":
            guard f.count >= 3 else { return nil }
            return .dbt(.init(depthMeters: nonNeg(f[2])))
        case "MWV":
            guard f.count >= 5 else { return nil }
            let unit = f[3]
            let rawSpeed = nonNeg(f[2])
            let knots: Double? = rawSpeed.map { v in
                switch unit {
                case "M": return v * 1.9438444924
                case "K": return v / 1.852
                default: return v
                }
            }
            return .mwv(.init(angleDeg: angle360(f[0]), isTrue: f[1] == "T", speedKnots: knots, valid: f[4] == "A" && rawSpeed != nil))
        case "RSA":
            guard f.count >= 2 else { return nil }
            let stbd = (f[1] == "A") ? finite(f[0]) : nil
            let port = (f.count >= 4 && f[3] == "A") ? finite(f[2]) : nil
            guard stbd != nil || port != nil else { return nil }
            return .rsa(.init(starboardOrSingleDeg: stbd, portDeg: port))
        case "ZDA":
            guard f.count >= 4 else { return nil }
            let utcStr = f[0].nonEmpty
            let dd = Int(f[1]), mm = Int(f[2]), yy = Int(f[3])
            let unix = parseZDAUnix(utc: utcStr, day: dd, month: mm, year: yy)
            return .zda(.init(utc: utcStr, day: dd, month: mm, year: yy, unixSeconds: unix))
        case "VBW":
            guard f.count >= 6 else { return nil }
            let wValid = f[2] == "A"
            let gValid = f[5] == "A"
            return .vbw(.init(
                waterLongKnots: wValid ? finite(f[0]) : nil,
                waterTransKnots: wValid ? finite(f[1]) : nil,
                waterValid: wValid,
                groundLongKnots: gValid ? finite(f[3]) : nil,
                groundTransKnots: gValid ? finite(f[4]) : nil,
                groundValid: gValid
            ))
        default:
            return nil
        }
    }

    private static func cleanAISText(_ raw: String) -> String? {
        let trimmed = raw.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func finite(_ s: String) -> Double? {
        guard let v = Double(s), v.isFinite else { return nil }
        return v
    }

    private static func nonNeg(_ s: String) -> Double? {
        guard let v = finite(s), v >= 0 else { return nil }
        return v
    }

    private static func angle360(_ s: String) -> Double? {
        guard let v = finite(s), (0...360).contains(v) else { return nil }
        return v == 360 ? 0 : v
    }

    private static func parseZDAUnix(utc: String?, day: Int?, month: Int?, year: Int?) -> Double? {
        guard let u = utc, u.count >= 6, let d = day, let m = month, let y = year,
              (1970...2100).contains(y), (1...12).contains(m), (1...31).contains(d),
              let hh = Int(u.prefix(2)), let mm = Int(u.dropFirst(2).prefix(2)),
              let ss = Double(u.dropFirst(4)), (0...23).contains(hh), (0...59).contains(mm), (0..<61).contains(ss) else { return nil }
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        comps.year = y; comps.month = m; comps.day = d
        comps.hour = hh; comps.minute = mm; comps.second = Int(ss)
        comps.nanosecond = Int(((ss - floor(ss)) * 1_000_000_000).rounded())
        return comps.date?.timeIntervalSince1970
    }

    /// ddmm.mmmm / dddmm.mmmm → 十进制度；缺字段或半球非法返回 nil。
    static func coord(_ value: String, _ hemi: String, degDigits: Int) -> Double? {
        guard value.count > degDigits, let deg = Double(value.prefix(degDigits)),
              let minutes = Double(value.dropFirst(degDigits)), deg.isFinite, minutes.isFinite, deg >= 0, minutes >= 0, minutes < 60 else { return nil }
        let v = deg + minutes / 60
        guard v <= (degDigits == 2 ? 90 : 180) else { return nil }   // 越界纬经度拒收（审核 N-42）
        switch hemi {
        case "N", "E": return v
        case "S", "W": return -v
        default: return nil
        }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// IEC 61162-1 标准双向查询语句构造（自动附加 XOR 校验和与 CRLF）。
public enum NMEAQuery {
    public static func sentence(_ body: String) -> String {
        var xor: UInt8 = 0
        for b in body.utf8 { xor ^= b }
        return String(format: "$%@*%02X\r\n", body, xor)
    }

    /// 请求船载 AIS 立即回复 `$--SSD`（呼号、船名、A/B/C/D 尺寸）。
    public static let querySSD = sentence("ECAIQ,SSD")
    /// 请求船载 AIS 立即回复 `$--VSD`（船型、吃水、目的港、航行状态）。
    public static let queryVSD = sentence("ECAIQ,VSD")
}

/// 定位模式指示符白名单（审核 N-39）：A 自主 / D 差分 / P 精密 / R RTK 固定 / F RTK 浮点 视为真实定位；
/// N 无效、E 推算、M 手动、S 模拟一律不进融合。字段缺省（旧版 NMEA 无模式字段）按有效处理，由 status 位把关。
enum NMEAFix {
    static func real(_ mode: String?) -> Bool {
        guard let m = mode, !m.isEmpty else { return true }
        return ["A", "D", "P", "R", "F"].contains(m)
    }
}
