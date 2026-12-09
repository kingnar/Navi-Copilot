import Foundation

/// 顶标符号（`CS(TOPMAR01)`）：按顶标形状 TOPSHP 与宿主航标是否浮动选符号，
/// 对照表转述自 OpenCPN `s52cnsy.cpp` 的 `TOPMAR01`（GPL-2+）。宿主 = 与顶标同位置的浮标 / 灯船 / 灯浮。
public enum S57Topmark {
    /// 浮动航标：宿主物标类。
    public static let floatingHosts: Set<String> = ["BOYCAR", "BOYINB", "BOYISD", "BOYLAT", "BOYSAW", "BOYSPP", "LITFLT", "LITVES"]

    private static let floating: [Int: String] = [
        1: "TOPMAR02", 2: "TOPMAR04", 3: "TOPMAR10", 4: "TOPMAR12", 5: "TOPMAR13", 6: "TOPMAR14", 7: "TOPMAR65", 8: "TOPMAR17",
        9: "TOPMAR16", 10: "TOPMAR08", 11: "TOPMAR07", 12: "TOPMAR14", 13: "TOPMAR05", 14: "TOPMAR06", 17: "TMARDEF2", 18: "TOPMAR10",
        19: "TOPMAR13", 20: "TOPMAR14", 21: "TOPMAR13", 22: "TOPMAR14", 23: "TOPMAR14", 24: "TOPMAR02", 25: "TOPMAR04", 26: "TOPMAR10",
        27: "TOPMAR17", 28: "TOPMAR18", 29: "TOPMAR02", 30: "TOPMAR17", 31: "TOPMAR14", 32: "TOPMAR10", 33: "TMARDEF2",
    ]
    private static let fixed: [Int: String] = [
        1: "TOPMAR22", 2: "TOPMAR24", 3: "TOPMAR30", 4: "TOPMAR32", 5: "TOPMAR33", 6: "TOPMAR34", 7: "TOPMAR85", 8: "TOPMAR86",
        9: "TOPMAR36", 10: "TOPMAR28", 11: "TOPMAR27", 12: "TOPMAR14", 13: "TOPMAR25", 14: "TOPMAR26", 15: "TOPMAR88", 16: "TOPMAR87",
        17: "TMARDEF1", 18: "TOPMAR30", 19: "TOPMAR33", 20: "TOPMAR34", 21: "TOPMAR33", 22: "TOPMAR34", 23: "TOPMAR34", 24: "TOPMAR22",
        25: "TOPMAR24", 26: "TOPMAR30", 27: "TOPMAR86", 28: "TOPMAR89", 29: "TOPMAR22", 30: "TOPMAR86", 31: "TOPMAR14", 33: "TMARDEF1",
    ]

    /// 无 TOPSHP 画问号；表里没有的取值按宿主类型取缺省（浮动 TMARDEF2 / 固定 TMARDEF1）。
    public static func symbol(topshp: Int?, floating isFloating: Bool) -> String {
        guard let t = topshp else { return "QUESMRK1" }
        return (isFloating ? floating[t] ?? "TMARDEF2" : fixed[t] ?? "TMARDEF1")
    }

    /// 位置键（1e-7 度取整）：宿主判定按坐标完全相同匹配（OpenCPN 的 `_atPtPos` 同样按位置匹配）。
    public static func key(_ c: Coord) -> String { "\(Int((c.lon * 1e7).rounded())),\(Int((c.lat * 1e7).rounded()))" }
}
