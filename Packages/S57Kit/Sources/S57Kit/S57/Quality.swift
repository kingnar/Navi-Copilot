import Foundation

/// `CS(QUAPNT01)`：点要素定位质量低时的附加符号（转述自 OpenCPN `s52cnsy.cpp`，见 SPEC §8）。
/// QUAPOS 为 2…9 视为「不精确」：4 近似 → QUAPOS01，5 不确定 → QUAPOS02，7 / 8 报告 → QUAPOS03，其余 → 低精度问号。
public enum S57Quality {
    public static func pointSymbol(attrs: [String: S57Attr]) -> String? {
        guard let q = S57Hazard.int(attrs["QUAPOS"]), (2..<10).contains(q) else { return nil }
        switch q {
        case 4: return "QUAPOS01"
        case 5: return "QUAPOS02"
        case 7, 8: return "QUAPOS03"
        default: return "LOWACC01"   // OpenCPN 用 LOWACC03（图集里没有），这里取同族的 LOWACC01
        }
    }
}
