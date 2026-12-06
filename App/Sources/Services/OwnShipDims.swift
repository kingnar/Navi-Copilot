import Foundation
import NaviCore

/// 本船尺寸（天线到四边的距离，米），存 UserDefaults（非敏感）。
enum OwnShipDims {
    static var current: ShipDimensions {
        let d = UserDefaults.standard
        func g(_ k: String, _ def: Double) -> Double { d.object(forKey: k) as? Double ?? def }
        return ShipDimensions(toBow: g("dimBow", 120), toStern: g("dimStern", 70), toPort: g("dimPort", 16), toStarboard: g("dimStbd", 16))
    }
}
