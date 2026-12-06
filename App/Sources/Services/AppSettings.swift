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
    var follow = true

    init() {
        let d = UserDefaults.standard
        theme = ThemeMode(rawValue: d.string(forKey: "theme") ?? "") ?? .day
        distance = DistanceUnit(rawValue: d.string(forKey: "distUnit") ?? "") ?? .nm
        speed = SpeedUnit(rawValue: d.string(forKey: "speedUnit") ?? "") ?? .kn
        orientation = OrientationMode(rawValue: d.string(forKey: "orient") ?? "") ?? .north
    }
}
