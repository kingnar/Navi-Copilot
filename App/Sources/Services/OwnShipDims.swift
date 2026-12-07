import Foundation
import NaviCore

/// 本船**手填**尺寸（天线到四边的距离，米），存 UserDefaults（非敏感）。有效值见 `ConnectionModel.profile`。
enum OwnShipDims {
    /// 是否手填过（否则取内置演示值，来源标「默认」）。
    static var isSet: Bool { ["dimBow", "dimStern", "dimPort", "dimStbd"].contains { UserDefaults.standard.object(forKey: $0) != nil } }
    static var current: ShipDimensions {
        let d = UserDefaults.standard
        func g(_ k: String, _ def: Double) -> Double { d.object(forKey: k) as? Double ?? def }
        return ShipDimensions(toBow: g("dimBow", 120), toStern: g("dimStern", 70), toPort: g("dimPort", 16), toStarboard: g("dimStbd", 16))
    }
}
