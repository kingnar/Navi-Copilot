import SwiftUI
import UIKit
import NaviCore

enum ThemeMode: String, CaseIterable, Identifiable {
    case day, dusk, night
    var id: String { rawValue }
    var title: String { switch self { case .day: "白天"; case .dusk: "夜晚"; case .night: "红光" } }
}

/// 用户选的显示模式：白天 / 夜晚（深色）/ 红光（全红保暗适应）/ 自动（随系统深浅色）。
enum ThemeChoice: String, CaseIterable, Identifiable {
    case day, night, red, auto
    var id: String { rawValue }
    var title: String { switch self { case .day: "白天"; case .night: "夜晚"; case .red: "红光"; case .auto: "自动" } }
}

/// 昼 / 暮 / 夜只改配色，不重载 style。夜间全红单色（保暗适应），不使用系统蓝。
struct Palette {
    let water: UIColor, land: UIColor, own: UIColor, ownLine: UIColor, prediction: UIColor
    let danger: UIColor, caution: UIColor, safe: UIColor, receding: UIColor

    func color(_ l: RiskLevel) -> UIColor {
        switch l { case .danger: danger; case .caution: caution; case .safe: safe; case .receding: receding }
    }

    static func of(_ m: ThemeMode) -> Palette {
        func c(_ h: UInt32) -> UIColor { UIColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        switch m {
        case .day:
            return Palette(water: c(0xD6E8F2), land: c(0xEFE9D8), own: c(0x0B3D91), ownLine: c(0x0B3D91), prediction: c(0x0B3D91),
                           danger: c(0xD32F2F), caution: c(0xF59E0B), safe: c(0x2E8B57), receding: c(0x8A949E))
        case .dusk:
            return Palette(water: c(0x10171E), land: c(0x24211C), own: c(0xD8DEE6), ownLine: c(0xD8DEE6), prediction: c(0xB8C0CA),
                           danger: c(0xFF5A4F), caution: c(0xE0A030), safe: c(0x4FA070), receding: c(0x6B7580))
        case .night:
            return Palette(water: c(0x120000), land: c(0x3A0A0A), own: c(0xD94848), ownLine: c(0xD94848), prediction: c(0xA83838),
                           danger: c(0xEE4444), caution: c(0xB84040), safe: c(0x802828), receding: c(0x501818))
        }
    }

    /// 界面控件强调色；夜间不出现蓝光。
    func accent(_ m: ThemeMode) -> Color {
        switch m { case .day: Color(red: 0.04, green: 0.24, blue: 0.57); case .dusk: Color(red: 0.85, green: 0.87, blue: 0.90); case .night: Color(red: 0.85, green: 0.28, blue: 0.28) }
    }
}

enum DistanceUnit: String, CaseIterable, Identifiable { case nm, km; var id: String { rawValue } }
enum SpeedUnit: String, CaseIterable, Identifiable { case kn, ms; var id: String { rawValue }
    var title: String { self == .kn ? "节" : "米/秒" } }

enum Fmt {
    static func distance(_ m: Double, _ u: DistanceUnit) -> String {
        switch u {
        case .nm: m < 0.1 * Units.metresPerNauticalMile ? String(format: "%.0f m", m) : String(format: "%.2f nm", m / Units.metresPerNauticalMile)
        case .km: m < 1000 ? String(format: "%.0f m", m) : String(format: "%.2f km", m / 1000)
        }
    }
    static func speed(_ kn: Double, _ u: SpeedUnit) -> String {
        u == .kn ? String(format: "%.1f kn", kn) : String(format: "%.2f m/s", kn * Units.mpsPerKnot)
    }
    static func tcpa(_ s: Double?) -> String {
        guard let s else { return "—" }
        return s < 90 ? String(format: "%.0f s", s) : String(format: "%.1f min", s / 60)
    }
}
