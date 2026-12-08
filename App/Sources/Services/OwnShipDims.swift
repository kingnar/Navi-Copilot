import Foundation
import NaviCore

/// 本船**手填备选**尺寸、PPU 天线偏移、传感器融合偏好及多船 MMSI 档案库管理（非敏感数据）。
/// 自动收到的 AIS 静态与手填备选底稿物理隔离，自动到达绝不覆盖用户的手填底稿。
enum OwnShipDims {
    private static let dimKeys = ["dimBow", "dimStern", "dimPort", "dimStbd"]

    /// 是否手填过船体四向尺寸（否则实船模式下不得当有效尺寸）。
    static var isSet: Bool {
        dimKeys.contains { UserDefaults.standard.object(forKey: $0) != nil }
    }

    static var isDraughtSet: Bool {
        UserDefaults.standard.object(forKey: "ukcDraft") != nil
    }

    static var current: ShipDimensions {
        let d = UserDefaults.standard
        func g(_ k: String, _ def: Double) -> Double { d.object(forKey: k) as? Double ?? def }
        return ShipDimensions(toBow: g("dimBow", 120), toStern: g("dimStern", 70), toPort: g("dimPort", 16), toStarboard: g("dimStbd", 16))
    }

    static var manualDraught: Double {
        let u = UserDefaults.standard
        return u.object(forKey: "ukcDraft") as? Double ?? 10.0
    }

    static var dimsMode: FieldMode {
        let u = UserDefaults.standard
        if let raw = u.string(forKey: "ownDimsMode"), let m = FieldMode(rawValue: raw) { return m }
        if u.string(forKey: "ownProfileMode") == ProfileMode.manual.rawValue { return .manual }
        return .auto
    }

    static var draughtMode: FieldMode {
        let u = UserDefaults.standard
        if let raw = u.string(forKey: "ownDraughtMode"), let m = FieldMode(rawValue: raw) { return m }
        if u.string(forKey: "ownProfileMode") == ProfileMode.manual.rawValue { return .manual }
        return .auto
    }

    static var antennaMode: AntennaMode {
        let raw = UserDefaults.standard.string(forKey: "ownAntennaMode") ?? ""
        return AntennaMode(rawValue: raw) ?? .followPositionSource
    }

    static var manualPPUOffset: (toBow: Double, toPort: Double)? {
        let u = UserDefaults.standard
        guard let b = u.object(forKey: "ppuToBow") as? Double,
              let p = u.object(forKey: "ppuToPort") as? Double else { return nil }
        return (b, p)
    }

    static func saveManualLengthBeam(length: Double, beam: Double, bowRatio: Double = 0.72, portRatio: Double = 0.5) {
        let u = UserDefaults.standard
        let toBow = (length * bowRatio).rounded()
        let toPort = (beam * portRatio).rounded()
        u.set(toBow, forKey: "dimBow")
        u.set(max(0, length - toBow), forKey: "dimStern")
        u.set(toPort, forKey: "dimPort")
        u.set(max(0, beam - toPort), forKey: "dimStbd")
    }
}

/// 传感器融合与主动查询偏好（存 UserDefaults）。
enum SensorPrefs {
    /// 用户是否已做过选择（未做过则首次 TCP 连接时询问）。
    static var allowActiveAISQueryDecided: Bool { UserDefaults.standard.object(forKey: "allowActiveAISQuery") != nil }
    static var allowActiveAISQuery: Bool {
        get {
            if UserDefaults.standard.object(forKey: "allowActiveAISQuery") == nil { return false }   // 默认关闭（审核 N-14）
            return UserDefaults.standard.bool(forKey: "allowActiveAISQuery")
        }
        set { UserDefaults.standard.set(newValue, forKey: "allowActiveAISQuery") }
    }

    static var useNMEAHeading: Bool {
        get {
            if UserDefaults.standard.object(forKey: "fusionUseNMEAHeading") == nil { return true }
            return UserDefaults.standard.bool(forKey: "fusionUseNMEAHeading")
        }
        set { UserDefaults.standard.set(newValue, forKey: "fusionUseNMEAHeading") }
    }

    static var ignoreOwnAISHeading: Bool {
        get { UserDefaults.standard.bool(forKey: "fusionIgnoreOwnAISHeading") }
        set { UserDefaults.standard.set(newValue, forKey: "fusionIgnoreOwnAISHeading") }
    }

    static var ignoreOwnAISROT: Bool {
        get { UserDefaults.standard.bool(forKey: "fusionIgnoreOwnAISROT") }
        set { UserDefaults.standard.set(newValue, forKey: "fusionIgnoreOwnAISROT") }
    }

    static var nmeaHeadingOffsetDeg: Double {
        get { UserDefaults.standard.double(forKey: "fusionNMEAHeadingOffset") }
        set { UserDefaults.standard.set(newValue, forKey: "fusionNMEAHeadingOffset") }
    }

    static var posSourcePref: String {
        get { UserDefaults.standard.string(forKey: "fusionPosSource") ?? "auto" }
        set { UserDefaults.standard.set(newValue, forKey: "fusionPosSource") }
    }

    static var hdgSourcePref: String {
        get { UserDefaults.standard.string(forKey: "fusionHdgSource") ?? "auto" }
        set { UserDefaults.standard.set(newValue, forKey: "fusionHdgSource") }
    }

    static var rotSourcePref: String {
        get { UserDefaults.standard.string(forKey: "fusionRotSource") ?? "auto" }
        set { UserDefaults.standard.set(newValue, forKey: "fusionRotSource") }
    }

    static func buildFusionConfig() -> FusionConfig {
        var cfg = FusionConfig()
        cfg.useNMEAHeading = useNMEAHeading
        cfg.ignoreOwnAISHeading = ignoreOwnAISHeading
        cfg.ignoreOwnAISROT = ignoreOwnAISROT
        cfg.nmeaHeadingOffsetDeg = nmeaHeadingOffsetDeg
        switch posSourcePref {
        case "gnss": cfg.pinned[.position] = .gnss
        case "ais": cfg.pinned[.position] = .ownAIS
        default: break
        }
        switch hdgSourcePref {
        case "nmea": cfg.pinned[.heading] = .nmeaHeading
        case "ais": cfg.pinned[.heading] = .ownAIS
        default: break
        }
        switch rotSourcePref {
        case "terminal": cfg.pinned[.rot] = .terminalROT
        case "ais": cfg.pinned[.rot] = .ownAIS
        case "derived": cfg.preferDerivedROT = true
        default: break
        }
        let delay = UserDefaults.standard.double(forKey: "linkDelaySec")
        if delay > 0 { cfg.sourceDelay["VDO"] = delay }
        return cfg
    }
}

/// 按 Wi-Fi `/24` 子网记忆上次成功收到 NMEA 数据的插头端点。
struct RememberedPlug: Codable, Equatable {
    var transport: TransportKind
    var host: String?
    var port: UInt16
    var name: String

    private static let storeKey = "rememberedPlugBySubnet"

    static func load(forLocalIPv4 ip: String?) -> RememberedPlug? {
        guard let ip, let prefix = DevicePresets.prefix24(ip),
              let data = UserDefaults.standard.data(forKey: storeKey),
              let map = try? JSONDecoder().decode([String: RememberedPlug].self, from: data) else { return nil }
        return map[prefix]
    }

    static func save(_ plug: RememberedPlug, forLocalIPv4 ip: String?) {
        guard let ip, let prefix = DevicePresets.prefix24(ip) else { return }
        var map: [String: RememberedPlug] = [:]
        if let data = UserDefaults.standard.data(forKey: storeKey),
           let decoded = try? JSONDecoder().decode([String: RememberedPlug].self, from: data) {
            map = decoded
        }
        map[prefix] = plug
        if let enc = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(enc, forKey: storeKey)
        }
    }
}

/// 本地多船 MMSI 档案库存储（`Application Support/NaviCopilot/ownships.json`）。
@MainActor
final class OwnShipStore {
    static let shared = OwnShipStore()
    private(set) var db = OwnShipDatabase()

    private var fileURL: URL {
        let dir = URL.applicationSupportDirectory.appending(path: "NaviCopilot", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "ownships.json")
    }

    private init() {
        if let data = try? Data(contentsOf: fileURL), let decoded = try? OwnShipDatabase.decodeJSON(data) {
            db = decoded
        }
        migrateLegacyUserDefaults()
    }

    private func migrateLegacyUserDefaults() {
        let u = UserDefaults.standard
        var changed = false
        for (k, v) in u.dictionaryRepresentation() where k.hasPrefix("ownStaticCache.") {
            if let data = v as? Data, let st = try? JSONDecoder().decode(OwnStatic.self, from: data), db.record(for: st.mmsi) == nil {
                db.upsertAIS(st, unixNow: st.updatedAt)
                changed = true
            }
        }
        if changed { persist() }
    }

    func record(for mmsi: Int?) -> VesselRecord? { db.record(for: mmsi) }

    func upsertAIS(_ st: OwnStatic) {
        db.upsertAIS(st, unixNow: Date().timeIntervalSince1970)
        UserDefaults.standard.set(st.mmsi, forKey: "lastOwnMMSI")
        persist()
    }

    func setPPUOffset(_ dims: ShipDimensions?, for mmsi: Int) {
        db.setPPUOffset(dims, for: mmsi)
        persist()
    }

    func setManualDraught(_ d: Double?, for mmsi: Int) {
        db.setManualDraught(d, for: mmsi)
        persist()
    }

    private func persist() {
        if let data = try? db.encodeJSON() {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
