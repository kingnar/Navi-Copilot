import Foundation

public struct AISTarget: Sendable, Equatable, Identifiable {
    public var id: Int { mmsi }
    public var mmsi: Int
    public var isClassB = false
    public var name: String?
    public var shipType: Int?
    public var dims: ShipDimensions?
    public var lat: Double?
    public var lon: Double?
    public var sogKnots: Double?
    public var cogDeg: Double?
    public var headingDeg: Double?
    public var navStatus: Int?
    public var lastPositionAt: Double?
    public var lastSeen: Double
    /// 连续「低速」位置报告次数（SOG < 0.3 kn），用于系泊判定。
    public var slowCount = 0

    public var motion: MotionState? {
        guard let lat, let lon else { return nil }
        return MotionState(lat: lat, lon: lon, sogKnots: sogKnots ?? 0, cogDeg: cogDeg ?? 0, headingDeg: headingDeg, dims: dims)
    }
}

/// AIS 目标库：合并动态与静态报文、排除本船、按时龄过期。纯值类型，调用方串行持有。
public struct AISTargetStore: Sendable {
    public private(set) var targets: [Int: AISTarget] = [:]
    public var ownMMSI: Int?
    public var expirySeconds = 600.0
    public private(set) var ignoredOwnReports = 0

    public init(ownMMSI: Int? = nil) { self.ownMMSI = ownMMSI }

    /// `fromOwnChannel` 表示来自 VDO（本船自身）；VDM 里 MMSI 与本船相同的也剔除。
    public mutating func ingest(_ msg: AISMessage, fromOwnChannel: Bool = false, at t: Double) {
        if fromOwnChannel && ownMMSI == nil { ownMMSI = msg.mmsi }   // VDO 的 MMSI 即本船，之后 VDM 回显也剔除（审 P10）
        if fromOwnChannel || msg.mmsi == ownMMSI { ignoredOwnReports += 1; return }
        var tg = targets[msg.mmsi] ?? AISTarget(mmsi: msg.mmsi, lastSeen: t)
        tg.lastSeen = t
        switch msg {
        case .position(let p):
            tg.isClassB = (p.type == 18)
            if let la = p.latitude, let lo = p.longitude {
                tg.lat = la; tg.lon = lo; tg.lastPositionAt = t
                tg.sogKnots = p.sogKnots; tg.cogDeg = p.cog
                tg.headingDeg = p.heading.map(Double.init)
                if let st = p.navStatus { tg.navStatus = st }
                if let s = p.sogKnots, s < 0.3 { tg.slowCount += 1 } else { tg.slowCount = 0 }
            }
        case .staticVoyage(let s):
            tg.name = s.shipName.nonEmpty ?? tg.name
            tg.shipType = s.shipType
            if s.lengthMetres != nil { tg.dims = ShipDimensions(toBow: Double(s.toBow), toStern: Double(s.toStern),
                                                                toPort: Double(s.toPort), toStarboard: Double(s.toStarboard)) }
        case .classBStatic(let b):
            tg.isClassB = true
            if let n = b.shipName?.nonEmpty { tg.name = n }
            if let ty = b.shipType { tg.shipType = ty }
            if let bow = b.toBow, let st = b.toStern, let po = b.toPort, let sb = b.toStarboard, bow + st > 0 {
                tg.dims = ShipDimensions(toBow: Double(bow), toStern: Double(st), toPort: Double(po), toStarboard: Double(sb))
            }
        case .longRange(let l):
            if tg.lastPositionAt == nil, let la = l.latitude, let lo = l.longitude {
                tg.lat = la; tg.lon = lo; tg.lastPositionAt = t
            }
        }
        targets[msg.mmsi] = tg
    }

    /// 把某目标认定为本船：此后其报文按本船剔除，并移出目标列表；返回其数据供回填尺寸。
    public mutating func adoptAsOwn(mmsi: Int) -> AISTarget? {
        ownMMSI = mmsi
        return targets.removeValue(forKey: mmsi)
    }

    public mutating func prune(now: Double) {
        targets = targets.filter { now - $0.value.lastSeen <= expirySeconds }
    }
}

public struct TargetAssessment: Sendable, Equatable {
    public var mmsi: Int
    public var cpa: CPAResult
    /// 未经系泊抑制的等级。
    public var rawLevel: RiskLevel
    /// 显示 / 告警用等级。
    public var level: RiskLevel
    public var suppressedAsMoored: Bool
}

public enum RiskAssessor {
    /// 拖带船（31、32）、引航船（50）、拖轮（52）一律不抑制。
    static let neverSuppressTypes: Set<Int> = [31, 32, 50, 52]

    /// 靠泊模式的系泊判定：NavStatus = 5，或连续 3 次报告 SOG < 0.3 kn 且距任一泊位线 < 50 m。默认值待实录校准。
    public static func isMoored(_ t: AISTarget, distanceToNearestBerthLine: Double?) -> Bool {
        if let ty = t.shipType, neverSuppressTypes.contains(ty) { return false }
        if t.navStatus == 5 { return true }
        if t.slowCount >= 3, let d = distanceToNearestBerthLine, d < 50 { return true }
        return false
    }

    /// 评估全部目标。`berthMode` 为真时对系泊目标只降等级（上限 `.safe`），不隐藏。
    public static func assess(own: MotionState, targets: [AISTarget], berthMode: Bool,
                              berthDistance: (AISTarget) -> Double? = { _ in nil },
                              config: CPAConfig = .init()) -> [TargetAssessment] {
        targets.compactMap { t in
            guard let m = t.motion else { return nil }
            let r = CPA.compute(own: own, target: m, config: config)
            let raw = CPA.level(r, config: config)
            let moored = berthMode && isMoored(t, distanceToNearestBerthLine: berthDistance(t))
            let shown = moored ? min(raw, .safe) : raw
            return TargetAssessment(mmsi: t.mmsi, cpa: r, rawLevel: raw, level: shown, suppressedAsMoored: moored && raw > .safe)
        }
    }
}
