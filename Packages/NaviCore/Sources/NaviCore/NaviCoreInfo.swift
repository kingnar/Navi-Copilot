import Foundation

/// 核心库的静态信息。M0 仅用于验证包与 App 的链接，后续里程碑在此包内加入 NMEA / AIS / 靠泊等模块。
public enum NaviCoreInfo {
    /// 首屏与关于页必须展示的免责声明（净室与合规边界第 6 条）。
    public static let disclaimer =
        "辅助参考工具，非型式认可设备，不替代 ECDIS 与正规瞭望，后台不监视。"

    public static let schemaVersion = 1
}
