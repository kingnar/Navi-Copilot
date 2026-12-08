// 由 scripts/gen_s52_tables.py --swift 生成，勿手改。
// 来源：OpenCPN chartsymbols.xml（GPL）的 S-52 色表条目；用户 2026-12-08 决定先用，仅个人自用。
// 分发 IPA / 源码给他人前，必须改用 IHO 原文派生数据或按 GPL 开源，见 docs/spec/S52_PORTRAYAL_SPEC.md §7。
import UIKit

enum S52Palette {
    /// 色名 → (r, g, b)，每个主题一张表。
    static func rgb(_ theme: ThemeMode) -> [String: (UInt8, UInt8, UInt8)] {
        switch theme {
        case .day: return [
            "DEPIT": (131, 178, 149),
            "DEPVS": (115, 182, 239),
            "DEPMS": (152, 197, 242),
            "DEPMD": (186, 213, 225),
            "DEPDW": (212, 234, 238),
            "DEPSC": (82, 90, 92),
            "DEPCN": (125, 137, 140),
            "SNDG1": (125, 137, 140),
            "SNDG2": (7, 7, 7),
            "LANDA": (201, 185, 122),
            "LANDF": (139, 102, 31),
            "CSTLN": (82, 90, 92),
            "CHBRN": (177, 145, 57),
            "CHGRD": (125, 137, 140),
            "CHBLK": (7, 7, 7),
            "NODTA": (163, 180, 183),
            "LITRD": (241, 84, 105),
            "LITGN": (104, 228, 86),
            "LITYW": (244, 218, 72),
            "CHMGD": (197, 69, 195),
            "OUTLW": (7, 7, 7),
        ]
        case .dusk: return [
            "DEPIT": (21, 37, 31),
            "DEPVS": (22, 35, 47),
            "DEPMS": (21, 27, 33),
            "DEPMD": (12, 14, 15),
            "DEPDW": (7, 7, 7),
            "DEPSC": (54, 60, 61),
            "DEPCN": (41, 46, 46),
            "SNDG1": (41, 46, 46),
            "SNDG2": (71, 78, 79),
            "LANDA": (44, 41, 27),
            "LANDF": (76, 56, 17),
            "CSTLN": (54, 60, 61),
            "CHBRN": (54, 44, 17),
            "CHGRD": (54, 60, 61),
            "CHBLK": (54, 60, 61),
            "NODTA": (41, 46, 46),
            "LITRD": (80, 28, 35),
            "LITGN": (35, 76, 29),
            "LITYW": (81, 73, 24),
            "CHMGD": (74, 58, 81),
            "OUTLW": (7, 7, 7),
        ]
        case .night: return [
            "DEPIT": (8, 11, 9),
            "DEPVS": (3, 4, 19),
            "DEPMS": (3, 4, 19),
            "DEPMD": (7, 7, 7),
            "DEPDW": (7, 7, 7),
            "DEPSC": (37, 41, 41),
            "DEPCN": (31, 34, 35),
            "SNDG1": (31, 34, 35),
            "SNDG2": (43, 48, 48),
            "LANDA": (13, 10, 8),
            "LANDF": (23, 17, 5),
            "CSTLN": (37, 41, 41),
            "CHBRN": (15, 13, 5),
            "CHGRD": (31, 34, 35),
            "CHBLK": (31, 34, 35),
            "NODTA": (7, 7, 7),
            "LITRD": (59, 17, 10),
            "LITGN": (22, 34, 7),
            "LITYW": (41, 33, 10),
            "CHMGD": (52, 18, 52),
            "OUTLW": (7, 7, 7),
        ]
        }
    }
    static func color(_ token: String, _ theme: ThemeMode) -> UIColor {
        let c = rgb(theme)[token] ?? (255, 0, 255)   // 缺色名用洋红，一眼可见
        return UIColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
    }
}
