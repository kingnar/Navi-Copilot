import Foundation
import Observation

/// 显示设置（主题、单位、地图朝向）。写 UserDefaults；纯显示偏好，不含任何密钥。
@MainActor
@Observable
final class AppSettings {
    /// 夜晚 / 红光的亮度（0.15…1，越小越暗）。
    var dimLevel: Double { didSet { UserDefaults.standard.set(dimLevel, forKey: "dimLevel") } }
    var themeChoice: ThemeChoice { didSet { UserDefaults.standard.set(themeChoice.rawValue, forKey: "themeChoice") } }
    /// 系统当前是否深色（由界面层同步，「自动」模式用）。
    var systemDark = false
    /// 实际生效的配色：自动 = 系统深色用夜晚、浅色用白天。
    var theme: ThemeMode {
        switch themeChoice { case .day: .day; case .night: .dusk; case .red: .night; case .auto: systemDark ? .dusk : .day }
    }
    var distance: DistanceUnit { didSet { UserDefaults.standard.set(distance.rawValue, forKey: "distUnit") } }
    var speed: SpeedUnit { didSet { UserDefaults.standard.set(speed.rawValue, forKey: "speedUnit") } }
    var orientation: OrientationMode { didSet { UserDefaults.standard.set(orientation.rawValue, forKey: "orient") } }
    var baseStyle: BaseStyle { didSet { UserDefaults.standard.set(baseStyle.rawValue, forKey: "baseStyle") } }
    /// Open Waters 两个样式可同时选中。
    var owSeamap: Bool { didSet { UserDefaults.standard.set(owSeamap, forKey: "owSeamap"); normalizeOW() } }
    var owSeascape: Bool { didSet { UserDefaults.standard.set(owSeascape, forKey: "owSeascape"); normalizeOW() } }
    /// MapTiler 已保存的地图选择（密钥在 Keychain，不在这里）。
    var mtMap: MapTilerMap { didSet { UserDefaults.standard.set(mtMap.rawValue, forKey: "mtMap") } }
    var mtCustom: String { didSet { UserDefaults.standard.set(mtCustom, forKey: "mtCustom") } }
    /// 点「保存」时自增，触发样式按新密钥 / 新选择重载。
    var mtRevision = 0
    /// 在线样式加载失败时的提示（已自动退回离线底图）。
    var styleNote: String?
    /// MapLibre 环境缓存上限（MB）。仅缓存浏览过的瓦片，遵守服务器缓存头；不是离线包。
    var cacheMB: Int { didSet { UserDefaults.standard.set(cacheMB, forKey: "cacheMB") } }
    var follow = true

    init() {
        let d = UserDefaults.standard
        if let c = ThemeChoice(rawValue: d.string(forKey: "themeChoice") ?? "") { themeChoice = c }
        else {   // 迁移旧版：day / dusk / night → 白天 / 夜晚 / 红光；从未设过则自动
            switch d.string(forKey: "theme") { case "day": themeChoice = .day; case "dusk": themeChoice = .night; case "night": themeChoice = .red; default: themeChoice = .auto }
        }
        dimLevel = d.object(forKey: "dimLevel") as? Double ?? 0.45
        distance = DistanceUnit(rawValue: d.string(forKey: "distUnit") ?? "") ?? .nm
        speed = SpeedUnit(rawValue: d.string(forKey: "speedUnit") ?? "") ?? .kn
        cacheMB = d.object(forKey: "cacheMB") as? Int ?? 500
        let raw = d.string(forKey: "baseStyle") ?? ""
        // 迁移 0.8.4 及以前的 seamap / seascape 取值
        baseStyle = BaseStyle(rawValue: raw) ?? (raw == "seamap" || raw == "seascape" ? .openWaters : .offline)
        owSeamap = d.object(forKey: "owSeamap") as? Bool ?? (raw != "seascape")
        owSeascape = d.object(forKey: "owSeascape") as? Bool ?? true
        mtMap = MapTilerMap(rawValue: d.string(forKey: "mtMap") ?? "") ?? .satellite
        mtCustom = d.string(forKey: "mtCustom") ?? ""
        orientation = OrientationMode(rawValue: d.string(forKey: "orient") ?? "") ?? .north
    }

    /// 至少保留一个：两个都关时把另一个打开。
    private func normalizeOW() {
        if !owSeamap && !owSeascape { owSeamap = true }
    }

    /// 地图实际要加载的样式。MapTiler 未保存密钥或地址无效时退回离线。
    /// `rasterBase`：已选了栅格底图（OSM / 天地图影像 / 自定义底图）→ 矢量样式退回离线（它只在栅格下面垫陆地），互斥。
    func styleSelection(rasterBase: Bool = false) -> StyleSelection {
        _ = mtRevision   // 保存密钥后让依赖本函数的视图重算
        if rasterBase { return StyleSelection() }
        switch baseStyle {
        case .offline: return StyleSelection()
        case .liberty, .bright, .positron:
            return StyleSelection(base: baseStyle, url: URL(string: "https://tiles.openfreemap.org/styles/\(baseStyle.rawValue)"),
                                  attribution: "OpenFreeMap © OpenMapTiles Data from OpenStreetMap")
        case .openWaters:
            let warn = "不得用于航行"
            if owSeascape && !owSeamap {
                return StyleSelection(base: .openWaters, url: URL(string: "https://tiles.openwaters.io/seascape/style.json"),
                                      attribution: "© Open Waters: Seascape（ODbL）｜© OpenStreetMap contributors｜水深未归算基准面，\(warn)")
            }
            return StyleSelection(base: .openWaters, url: URL(string: "https://tiles.openwaters.io/seamap/style.json"),
                                  attribution: "© Open Waters: Seamap（CC BY 4.0）" + (owSeascape ? "、Seascape（ODbL）" : "") + "｜© OpenStreetMap contributors｜" + (owSeascape ? "水深未归算基准面，" : "") + warn,
                                  hideSeascapeLayers: !owSeascape)
        case .mapTiler:
            guard let key = MapTilerKey.saved else { return StyleSelection() }
            let attr = "© MapTiler © OpenStreetMap contributors"
            switch mtMap {
            case .vector: return StyleSelection(base: .mapTiler, url: nil, attribution: attr, mapTilerVector: true, key: key)
            case .custom:
                guard let u = MapTilerKey.customURL(mtCustom, key: key) else { return StyleSelection() }
                return StyleSelection(base: .mapTiler, url: u, attribution: attr, key: key)
            default:
                guard let id = mtMap.styleID, let u = MapTilerKey.styleURL(path: "/maps/\(id)/style.json", key: key) else { return StyleSelection() }
                return StyleSelection(base: .mapTiler, url: u, attribution: attr, key: key)
            }
        }
    }
}
