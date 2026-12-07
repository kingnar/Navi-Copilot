import Foundation
import Observation

/// 显示设置（主题、单位、地图朝向）。写 UserDefaults；纯显示偏好，不含任何密钥。
@MainActor
@Observable
final class AppSettings {
    var theme: ThemeMode { didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") } }
    var distance: DistanceUnit { didSet { UserDefaults.standard.set(distance.rawValue, forKey: "distUnit") } }
    var speed: SpeedUnit { didSet { UserDefaults.standard.set(speed.rawValue, forKey: "speedUnit") } }
    var orientation: OrientationMode { didSet { UserDefaults.standard.set(orientation.rawValue, forKey: "orient") } }
    var baseStyle: BaseStyle { didSet { UserDefaults.standard.set(baseStyle.rawValue, forKey: "baseStyle") } }
    /// 在线样式加载失败时的提示（已自动退回离线底图）。
    var styleNote: String?
    /// MapLibre 环境缓存上限（MB）。仅缓存浏览过的瓦片，遵守服务器缓存头；不是离线包。
    var cacheMB: Int { didSet { UserDefaults.standard.set(cacheMB, forKey: "cacheMB") } }
    var follow = true

    init() {
        let d = UserDefaults.standard
        theme = ThemeMode(rawValue: d.string(forKey: "theme") ?? "") ?? .day
        distance = DistanceUnit(rawValue: d.string(forKey: "distUnit") ?? "") ?? .nm
        speed = SpeedUnit(rawValue: d.string(forKey: "speedUnit") ?? "") ?? .kn
        cacheMB = d.object(forKey: "cacheMB") as? Int ?? 500
        baseStyle = BaseStyle(rawValue: d.string(forKey: "baseStyle") ?? "") ?? .offline
        orientation = OrientationMode(rawValue: d.string(forKey: "orient") ?? "") ?? .north
    }
}
