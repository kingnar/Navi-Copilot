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
        public var valid: Bool { quality > 0 && latitude != nil && longitude != nil }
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
        public var valid: Bool { statusA && latitude != nil && longitude != nil && mode != "N" }
    }
    public struct VTG: Equatable, Sendable {
        public var cogTrue: Double?
        public var cogMagnetic: Double?
        public var sogKnots: Double?
        public var mode: String?
        public var valid: Bool { mode != "N" && sogKnots != nil }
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
        public var valid: Bool { headingTrue != nil && mode != "V" }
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
                guard f.count >= 11, let v = Double(f[9]) else { return nil }
                return f[10] == "W" ? -v : v
            }()
            return .rmc(.init(utc: f[0].nonEmpty, date: f[8].nonEmpty, statusA: f[1] == "A",
                              latitude: coord(f[2], f[3], degDigits: 2),
                              longitude: coord(f[4], f[5], degDigits: 3),
                              sogKnots: Double(f[6]), cogTrue: Double(f[7]),
                              magneticVariation: magVar, mode: f.count >= 12 ? f[11].nonEmpty : nil))
        case "VTG":
            guard f.count >= 7 else { return nil }
            // 经典格式：cogT,T,cogM,M,sogKn,N,kmh,K[,mode]
            return .vtg(.init(cogTrue: Double(f[0]), cogMagnetic: Double(f[2]), sogKnots: Double(f[4]),
                              mode: f.count >= 9 ? f[8].nonEmpty : nil))
        case "HDT":
            guard f.count >= 1 else { return nil }
            return .hdt(.init(headingTrue: Double(f[0])))
        case "ROT":
            guard f.count >= 2 else { return nil }
            return .rot(.init(degPerMin: Double(f[0]), valid: f[1] == "A" && Double(f[0]) != nil))
        case "THS":
            guard f.count >= 2 else { return nil }
            return .ths(.init(headingTrue: Double(f[0]), mode: f[1].nonEmpty))
        case "VHW":
            guard f.count >= 5 else { return nil }
            return .vhw(.init(stwKnots: Double(f[4]), headingTrue: Double(f[0])))
        case "GST":
            guard f.count >= 8 else { return nil }
            return .gst(.init(rmsMeters: Double(f[1]), latSigma: Double(f[5]), lonSigma: Double(f[6])))
        default:
            return nil
        }
    }

    /// ddmm.mmmm / dddmm.mmmm → 十进制度；缺字段或半球非法返回 nil。
    static func coord(_ value: String, _ hemi: String, degDigits: Int) -> Double? {
        guard value.count > degDigits, let deg = Double(value.prefix(degDigits)),
              let minutes = Double(value.dropFirst(degDigits)), minutes < 60 else { return nil }
        let v = deg + minutes / 60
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
