import Foundation

/// 首 / 中 / 尾矢量的共用死区常量（几何由 `OwnShipGraphics` 与 `ShipKinematics` 生成）。
public enum ShipVectors {
    public static let lateralDeadband = 0.03     // m/s，横向分量低于此视为无横移
    public static let speedDeadband = 0.02       // m/s，低于此不画线
}
