import Foundation

/// 潮汛等级（巨潮 / 大潮 / 中潮 / 小潮）。按农历日的经验规则划分，沿用 weather-briefing 项目的判定表；
/// 不是官方潮汐预报，只作进出港安排的提示，具体潮高以调和预报与纸质《潮汐表》为准。
public enum TideStrength: String, Sendable, CaseIterable {
    case superSpring = "巨潮", spring = "大潮", moderate = "中潮", neap = "小潮"

    public var hint: String {
        switch self {
        case .superSpring: "天文大潮峰值 · 潮差极大、潮流湍急，注意低潮浅水与急流"
        case .spring: "朔望活汛大潮 · 潮差显著、乘潮水深充裕，注意潮流增速"
        case .moderate: "大小潮过渡期 · 潮差与流速适中"
        case .neap: "上下弦小潮（死汛）· 潮差最小、高潮偏低，重载船请核验乘潮水深"
        }
    }
}

public struct LunarTideInfo: Sendable, Equatable {
    public let lunarMonth: Int
    public let isLeapMonth: Bool
    public let lunarDay: Int
    public let lunarText: String
    public let moonPhaseSymbol: String
    public let moonPhaseName: String
    public let strength: TideStrength
}

public enum LunarTide {
    private static let months = ["正月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "冬月", "腊月"]
    private static let days = ["初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
                               "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
                               "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"]

    /// 按北京时间换算农历日期与潮汛。
    public static func info(for date: Date) -> LunarTideInfo {
        var cal = Calendar(identifier: .chinese)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let c = cal.dateComponents([.month, .day], from: date)
        let m = max(1, min(12, c.month ?? 1)), d = max(1, min(30, c.day ?? 1))
        let leap = c.isLeapMonth ?? false
        let (sym, name) = moonPhase(day: d)
        return LunarTideInfo(lunarMonth: m, isLeapMonth: leap, lunarDay: d,
                             lunarText: "农历" + (leap ? "闰" : "") + months[m - 1] + days[d - 1],
                             moonPhaseSymbol: sym, moonPhaseName: name, strength: strength(month: m, day: d))
    }

    public static func strength(month: Int, day: Int) -> TideStrength {
        switch day {
        case 2, 3, 16, 17, 18: .superSpring
        case 19 where month == 8: .superSpring
        case 1, 4, 15, 19, 29, 30: .spring
        case 7, 8, 9, 10, 22, 23, 24, 25: .neap
        default: .moderate
        }
    }

    private static func moonPhase(day: Int) -> (String, String) {
        switch day {
        case 1: ("moonphase.new.moon", "朔月")
        case 2...6: ("moonphase.waxing.crescent", "蛾眉月")
        case 7...9: ("moonphase.first.quarter", "上弦月")
        case 10...14: ("moonphase.waxing.gibbous", "盈凸月")
        case 15...16: ("moonphase.full.moon", "望月")
        case 17...21: ("moonphase.waning.gibbous", "亏凸月")
        case 22...24: ("moonphase.last.quarter", "下弦月")
        default: ("moonphase.waning.crescent", "残月")
        }
    }
}
