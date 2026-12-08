import Foundation

/// 解码后的 AIS 报文。数值保持原始整数（与 ITU 定义的单位一致），换算与不可用值判断由计算属性提供。
public enum AISMessage: Equatable, Sendable {
    case position(AISPosition)            // 1/2/3/18
    case baseStation(AISBaseStation)      // 4
    case staticVoyage(AISStatic)          // 5
    case sarAircraft(AISSARAircraft)      // 9
    case safetyBroadcast(AISSafetyText)   // 14
    case classBExtended(AISClassBExtended) // 19
    case aton(AISAtoN)                    // 21
    case classBStatic(AISClassBStatic)    // 24 A/B
    case longRange(AISLongRange)          // 27

    public var mmsi: Int {
        switch self {
        case .position(let m): m.mmsi
        case .baseStation(let m): m.mmsi
        case .staticVoyage(let m): m.mmsi
        case .sarAircraft(let m): m.mmsi
        case .safetyBroadcast(let m): m.mmsi
        case .classBExtended(let m): m.position.mmsi
        case .aton(let m): m.mmsi
        case .classBStatic(let m): m.mmsi
        case .longRange(let m): m.mmsi
        }
    }
}

public struct AISPosition: Equatable, Sendable {
    public var type: Int
    public var repeatIndicator: Int
    public var mmsi: Int
    public var navStatus: Int?      // 仅 1/2/3
    public var rotRaw: Int?         // 仅 1/2/3，−128 = 无
    public var sogRaw: Int          // 0.1 kn；1023 = 不可用
    public var accuracy: Bool
    public var lonRaw: Int          // 1/10000 分；108600000 = 不可用
    public var latRaw: Int          // 1/10000 分；54600000 = 不可用
    public var cogRaw: Int          // 0.1°；3600 = 不可用
    public var headingRaw: Int      // °；511 = 不可用
    public var second: Int          // 60 = 不可用

    public var longitude: Double? { lonRaw == 108_600_000 ? nil : Self.inRange(Double(lonRaw) / 600_000, 180) }
    public var latitude: Double? { latRaw == 54_600_000 ? nil : Self.inRange(Double(latRaw) / 600_000, 90) }
    /// 越界值（标准哨兵之外的非法编码）一律视为不可用（审核 N-44）。
    static func inRange(_ v: Double, _ lim: Double) -> Double? { abs(v) <= lim ? v : nil }
    public var sogKnots: Double? { sogRaw == 1023 ? nil : Double(sogRaw) / 10 }
    public var cog: Double? { cogRaw >= 3600 ? nil : Double(cogRaw) / 10 }
    public var heading: Int? { (0...359).contains(headingRaw) ? headingRaw : nil }

    /// ROT_AIS → °/min（右转为正）。±127 = 快速转向无定量值，−128 = 无；这两种返回 nil，由调用方查 `rotState`。
    public var rotDegPerMin: Double? {
        guard let r = rotRaw, r != -128, abs(r) < 127 else { return nil }
        let v = (Double(abs(r)) / 4.733) * (Double(abs(r)) / 4.733)
        return r < 0 ? -v : v
    }
    public enum ROTState: Equatable, Sendable { case normal, fastTurnUnquantified(rightTurn: Bool), unavailable }
    public var rotState: ROTState {
        guard let r = rotRaw, r != -128 else { return .unavailable }
        if abs(r) == 127 { return .fastTurnUnquantified(rightTurn: r > 0) }
        return .normal
    }
}

public struct AISStatic: Equatable, Sendable {
    public var mmsi: Int
    public var imo: Int
    public var callsign: String
    public var shipName: String
    public var shipType: Int
    public var toBow: Int
    public var toStern: Int
    public var toPort: Int
    public var toStarboard: Int
    public var draughtDecimetres: Int
    public var destination: String

    public var lengthMetres: Int? { toBow + toStern > 0 ? toBow + toStern : nil }
    public var beamMetres: Int? { toPort + toStarboard > 0 ? toPort + toStarboard : nil }
}

public struct AISClassBExtended: Equatable, Sendable {
    public var position: AISPosition
    public var shipName: String
    public var shipType: Int
    public var toBow: Int
    public var toStern: Int
    public var toPort: Int
    public var toStarboard: Int

    public var lengthMetres: Int? { toBow + toStern > 0 ? toBow + toStern : nil }
    public var beamMetres: Int? { toPort + toStarboard > 0 ? toPort + toStarboard : nil }
}

public struct AISClassBStatic: Equatable, Sendable {
    public var mmsi: Int
    public var part: Int            // 0 = A, 1 = B
    public var shipName: String?    // A
    public var shipType: Int?       // B
    public var callsign: String?    // B
    public var toBow: Int?
    public var toStern: Int?
    public var toPort: Int?
    public var toStarboard: Int?
}

public struct AISLongRange: Equatable, Sendable {
    public var mmsi: Int
    public var navStatus: Int
    public var lonRaw: Int          // 1/10 分；181° = 108600
    public var latRaw: Int          // 1/10 分；91° = 54600
    public var sogKnots: Int        // 整节；63 = 不可用
    public var cog: Int             // 整度；511 = 不可用
    public var longitude: Double? { lonRaw == 108_600 ? nil : AISPosition.inRange(Double(lonRaw) / 600, 180) }
    public var latitude: Double? { latRaw == 54_600 ? nil : AISPosition.inRange(Double(latRaw) / 600, 90) }
}

/// AIS 类型 4：基站报告（岸台位置与 UTC 时间参考）。
public struct AISBaseStation: Equatable, Sendable {
    public var mmsi: Int
    public var year: Int
    public var month: Int
    public var day: Int
    public var hour: Int
    public var minute: Int
    public var second: Int
    public var lonRaw: Int
    public var latRaw: Int
    public var longitude: Double? { lonRaw == 108_600_000 ? nil : Self.inRange(Double(lonRaw) / 600_000, 180) }
    public var latitude: Double? { latRaw == 54_600_000 ? nil : Self.inRange(Double(latRaw) / 600_000, 90) }
    /// 越界值（标准哨兵之外的非法编码）一律视为不可用（审核 N-44）。
    static func inRange(_ v: Double, _ lim: Double) -> Double? { abs(v) <= lim ? v : nil }
}

/// AIS 类型 9：标准 SAR 搜救航空器位置报告（注意速度单位为整节 kn，非 0.1 kn）。
public struct AISSARAircraft: Equatable, Sendable {
    public var mmsi: Int
    public var altitudeMeters: Int?   // 4095 = 不可用
    public var sogKnots: Int?         // 1023 = 不可用
    public var lonRaw: Int
    public var latRaw: Int
    public var cogRaw: Int            // 0.1°；3600 = 不可用
    public var longitude: Double? { lonRaw == 108_600_000 ? nil : Self.inRange(Double(lonRaw) / 600_000, 180) }
    public var latitude: Double? { latRaw == 54_600_000 ? nil : Self.inRange(Double(latRaw) / 600_000, 90) }
    /// 越界值（标准哨兵之外的非法编码）一律视为不可用（审核 N-44）。
    static func inRange(_ v: Double, _ lim: Double) -> Double? { abs(v) <= lim ? v : nil }
    public var cog: Double? { cogRaw >= 3600 ? nil : Double(cogRaw) / 10 }
}

/// AIS 类型 14：安全相关广播电文。
public struct AISSafetyText: Equatable, Sendable {
    public var mmsi: Int
    public var text: String
}

/// AIS 类型 21：助航设备（AtoN）报告（含实体航标与虚拟航标、偏位标志）。
public struct AISAtoN: Equatable, Sendable {
    public var mmsi: Int
    public var atonType: Int          // 0..31
    public var name: String
    public var accuracy: Bool
    public var lonRaw: Int
    public var latRaw: Int
    public var toBow: Int
    public var toStern: Int
    public var toPort: Int
    public var toStarboard: Int
    public var offPosition: Bool
    public var virtualAton: Bool
    public var longitude: Double? { lonRaw == 108_600_000 ? nil : Self.inRange(Double(lonRaw) / 600_000, 180) }
    public var latitude: Double? { latRaw == 54_600_000 ? nil : Self.inRange(Double(latRaw) / 600_000, 90) }
    /// 越界值（标准哨兵之外的非法编码）一律视为不可用（审核 N-44）。
    static func inRange(_ v: Double, _ lim: Double) -> Double? { abs(v) <= lim ? v : nil }
}

public enum AISDecoder {
    /// 载荷长度不足、类型不支持时返回 nil（不抛错，未支持类型由上层计数）。
    public static func decode(_ bits: AISBits) -> AISMessage? {
        guard let type = bits.uint(0, 6), let rep = bits.uint(6, 2), let mmsi = bits.uint(8, 30) else { return nil }
        switch type {
        case 1, 2, 3:
            guard bits.count >= 168,
                  let st = bits.uint(38, 4), let rot = bits.int(42, 8), let sog = bits.uint(50, 10),
                  let acc = bits.flag(60), let lon = bits.int(61, 28), let lat = bits.int(89, 27),
                  let cog = bits.uint(116, 12), let hdg = bits.uint(128, 9), let sec = bits.uint(137, 6)
            else { return nil }
            return .position(.init(type: type, repeatIndicator: rep, mmsi: mmsi, navStatus: st, rotRaw: rot,
                                   sogRaw: sog, accuracy: acc, lonRaw: lon, latRaw: lat, cogRaw: cog,
                                   headingRaw: hdg, second: sec))
        case 9:
            guard bits.count >= 168,
                  let alt = bits.uint(38, 12), let sog = bits.uint(50, 10),
                  let lon = bits.int(61, 28), let lat = bits.int(89, 27), let cog = bits.uint(116, 12)
            else { return nil }
            return .sarAircraft(.init(mmsi: mmsi, altitudeMeters: alt == 4095 ? nil : alt,
                                      sogKnots: sog == 1023 ? nil : sog, lonRaw: lon, latRaw: lat, cogRaw: cog))
        case 14:
            guard bits.count >= 46 else { return nil }
            let chars = (bits.count - 40) / 6
            let msgText = chars > 0 ? (bits.text(40, chars: chars) ?? "") : ""
            return .safetyBroadcast(.init(mmsi: mmsi, text: msgText))
        case 18:
            guard bits.count >= 168,
                  let sog = bits.uint(46, 10), let acc = bits.flag(56), let lon = bits.int(57, 28),
                  let lat = bits.int(85, 27), let cog = bits.uint(112, 12), let hdg = bits.uint(124, 9),
                  let sec = bits.uint(133, 6)
            else { return nil }
            return .position(.init(type: type, repeatIndicator: rep, mmsi: mmsi, navStatus: nil, rotRaw: nil,
                                   sogRaw: sog, accuracy: acc, lonRaw: lon, latRaw: lat, cogRaw: cog,
                                   headingRaw: hdg, second: sec))
        case 4:
            guard bits.count >= 168,
                  let yr = bits.uint(38, 14), let mo = bits.uint(52, 4), let dy = bits.uint(56, 5),
                  let hr = bits.uint(61, 5), let mn = bits.uint(66, 6), let sc = bits.uint(72, 6),
                  let lon = bits.int(79, 28), let lat = bits.int(107, 27)
            else { return nil }
            return .baseStation(.init(mmsi: mmsi, year: yr, month: mo, day: dy, hour: hr, minute: mn, second: sc, lonRaw: lon, latRaw: lat))
        case 5:
            guard bits.count >= 422,
                  let imo = bits.uint(40, 30), let call = bits.text(70, chars: 7), let name = bits.text(112, chars: 20),
                  let stype = bits.uint(232, 8), let bow = bits.uint(240, 9), let stern = bits.uint(249, 9),
                  let port = bits.uint(258, 6), let stbd = bits.uint(264, 6), let draught = bits.uint(294, 8),
                  let dest = bits.text(302, chars: 20)
            else { return nil }
            return .staticVoyage(.init(mmsi: mmsi, imo: imo, callsign: call, shipName: name, shipType: stype,
                                       toBow: bow, toStern: stern, toPort: port, toStarboard: stbd,
                                       draughtDecimetres: draught, destination: dest))
        case 19:
            guard bits.count >= 312,
                  let sog = bits.uint(46, 10), let acc = bits.flag(56), let lon = bits.int(57, 28),
                  let lat = bits.int(85, 27), let cog = bits.uint(112, 12), let hdg = bits.uint(124, 9),
                  let sec = bits.uint(133, 6), let name = bits.text(143, chars: 20),
                  let stype = bits.uint(263, 8), let bow = bits.uint(271, 9), let stern = bits.uint(280, 9),
                  let port = bits.uint(289, 6), let stbd = bits.uint(295, 6)
            else { return nil }
            let pos = AISPosition(type: 19, repeatIndicator: rep, mmsi: mmsi, navStatus: nil, rotRaw: nil,
                                  sogRaw: sog, accuracy: acc, lonRaw: lon, latRaw: lat, cogRaw: cog,
                                  headingRaw: hdg, second: sec)
            return .classBExtended(.init(position: pos, shipName: name, shipType: stype,
                                         toBow: bow, toStern: stern, toPort: port, toStarboard: stbd))
        case 21:
            guard bits.count >= 272,
                  let aidType = bits.uint(38, 5), let baseName = bits.text(43, chars: 20),
                  let acc = bits.flag(163), let lon = bits.int(164, 28), let lat = bits.int(192, 27),
                  let bow = bits.uint(219, 9), let stern = bits.uint(228, 9),
                  let port = bits.uint(237, 6), let stbd = bits.uint(243, 6),
                  let offPosRaw = bits.flag(259), let virt = bits.flag(269),
                  let utcSec = bits.uint(253, 6)
            else { return nil }
            // ITU-R M.1371：偏位指示仅在 UTC 秒戳 ≤59 时有效，否则（60 = 不可用等）不得告警
            let offPos = offPosRaw && utcSec <= 59
            var fullName = baseName
            if bits.count > 272 {
                let extChars = min(14, (bits.count - 272) / 6)
                if extChars > 0, let ext = bits.text(272, chars: extChars), !ext.isEmpty {
                    fullName += ext
                }
            }
            return .aton(.init(mmsi: mmsi, atonType: aidType, name: fullName, accuracy: acc, lonRaw: lon, latRaw: lat,
                               toBow: bow, toStern: stern, toPort: port, toStarboard: stbd,
                               offPosition: offPos, virtualAton: virt))
        case 24:
            guard let part = bits.uint(38, 2) else { return nil }
            if part == 0 {
                guard bits.count >= 160, let name = bits.text(40, chars: 20) else { return nil }
                return .classBStatic(.init(mmsi: mmsi, part: 0, shipName: name))
            }
            guard part == 1, bits.count >= 162,
                  let stype = bits.uint(40, 8), let call = bits.text(90, chars: 7),
                  let bow = bits.uint(132, 9), let stern = bits.uint(141, 9),
                  let port = bits.uint(150, 6), let stbd = bits.uint(156, 6)
            else { return nil }
            return .classBStatic(.init(mmsi: mmsi, part: 1, shipType: stype, callsign: call,
                                       toBow: bow, toStern: stern, toPort: port, toStarboard: stbd))
        case 27:
            guard bits.count >= 96,
                  let st = bits.uint(40, 4), let lon = bits.int(44, 18), let lat = bits.int(62, 17),
                  let sog = bits.uint(79, 6), let cog = bits.uint(85, 9)
            else { return nil }
            return .longRange(.init(mmsi: mmsi, navStatus: st, lonRaw: lon, latRaw: lat, sogKnots: sog, cog: cog))
        default:
            return nil
        }
    }
}

extension AISClassBStatic {
    init(mmsi: Int, part: Int, shipName: String?) {
        self.init(mmsi: mmsi, part: part, shipName: shipName, shipType: nil, callsign: nil,
                  toBow: nil, toStern: nil, toPort: nil, toStarboard: nil)
    }
    init(mmsi: Int, part: Int, shipType: Int, callsign: String, toBow: Int, toStern: Int, toPort: Int, toStarboard: Int) {
        self.init(mmsi: mmsi, part: part, shipName: nil, shipType: shipType, callsign: callsign,
                  toBow: toBow, toStern: toStern, toPort: toPort, toStarboard: toStarboard)
    }
}
