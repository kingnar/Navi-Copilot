import Foundation

/// 数据源健康统计：各语句类型的数据率、最近更新、校验和错误激增告警。纯值类型，调用方串行持有。
public struct SourceHealth: Sendable {
    public struct Stat: Sendable, Equatable {
        public var count = 0
        public var lastAt = 0.0
        fileprivate var recent: [Double] = []
    }
    public struct Row: Sendable, Equatable, Identifiable {
        public var id: String { key }
        public var key: String          // "来源/类型"
        public var count: Int
        public var rateHz: Double?
        public var ageSeconds: Double
    }

    public private(set) var stats: [String: Stat] = [:]
    private var events: [(t: Double, ok: Bool)] = []
    public private(set) var proprietary: [String: Int] = [:]
    /// 校验和告警窗口与门槛（SEAiq 文档做法：5 min 内 ≥10 条且 ≥5%）；默认值，M1.5 后标定。
    public var errorWindow = 300.0, errorMin = 10, errorRatio = 0.05

    public init() {}

    public mutating func record(_ s: NMEASentence, source: String, at t: Double) {
        let key = "\(source)/\(s.isProprietary ? "P" + s.type : s.talker + s.type)"
        var st = stats[key] ?? Stat()
        st.count += 1; st.lastAt = t
        st.recent.append(t); if st.recent.count > 12 { st.recent.removeFirst() }
        stats[key] = st
        if s.isProprietary { proprietary[s.type, default: 0] += 1 }
        events.append((t, true)); prune(t)
    }

    public mutating func recordBad(at t: Double) { events.append((t, false)); prune(t) }

    private mutating func prune(_ t: Double) { events.removeAll { t - $0.t > errorWindow } }

    /// 近窗口内的错误数与总数。
    public func errorCounts(at t: Double) -> (bad: Int, total: Int) {
        let w = events.filter { t - $0.t <= errorWindow }
        return (w.filter { !$0.ok }.count, w.count)
    }

    public func checksumAlarm(at t: Double) -> Bool {
        let c = errorCounts(at: t)
        return c.bad >= errorMin && Double(c.bad) >= errorRatio * Double(c.total)
    }

    public func rows(at t: Double) -> [Row] {
        stats.map { k, v in
            var hz: Double?
            if v.recent.count >= 3, let f = v.recent.first, let l = v.recent.last, l > f { hz = Double(v.recent.count - 1) / (l - f) }
            return Row(key: k, count: v.count, rateHz: hz, ageSeconds: t - v.lastAt)
        }.sorted { $0.key < $1.key }
    }
}

/// 专有语句：只做厂商归属提示（据公开资料，待实测），字段含义须按厂商说明书或实录数据补齐后才解码。
public enum ProprietaryRegistry {
    public static func manufacturer(of type: String) -> String? {
        let hints: [(String, String)] = [("KSNTEK", "KSNTEK（据公开资料，待核实）"), ("COET", "CENKIN（含义待核实）"),
                                         ("COEP", "CENKIN（含义待核实）"), ("ADN", "AD Navigation（待核实）"),
                                         ("SIQ", "SEAiq（待核实）")]
        return hints.first { type.hasPrefix($0.0) }?.1
    }
}
