import Foundation

public struct TargetTrailPoint: Sendable, Equatable {
    public var lat: Double
    public var lon: Double
    public var t: Double
    public init(lat: Double, lon: Double, t: Double) { self.lat = lat; self.lon = lon; self.t = t }
}

public enum TargetCategory: String, Sendable, Equatable {
    case vessel, baseStation, sarAircraft, aton
}

public struct AISTarget: Sendable, Equatable, Identifiable {
    public var id: Int { mmsi }
    public var mmsi: Int
    public var category: TargetCategory = .vessel
    public var isClassB = false
    public var name: String?
    public var callsign: String?
    public var imo: Int?
    public var draughtMetres: Double?
    public var destination: String?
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
    /// AtoN 专用字段（Type 21）。
    public var atonType: Int?
    public var virtualAton = false
    public var offPosition = false
    /// SAR 航空器高度（m）。
    public var altitudeMeters: Int?
    /// 最近 30 点短期尾迹（移动 ≥ 40 m 或 ≥ 60 s 才追加）。
    public var trail: [TargetTrailPoint] = []

    /// 目标运动状态。SOG 不可用、或 SOG ≥ 0.5 kn 却无 COG 时返回 nil（运动未知，不得补 0 后照算 CPA；审核 N-35）。
    public var motion: MotionState? {
        guard let lat, let lon, let sog = sogKnots else { return nil }
        let cog: Double
        if let c = cogDeg { cog = c } else if sog < 0.5 { cog = 0 } else { return nil }
        return MotionState(lat: lat, lon: lon, sogKnots: sog, cogDeg: cog, headingDeg: headingDeg, dims: dims)
    }

    /// 目标位置超过此时龄（秒）不再参与 CPA 评估（默认值，待实录标定；Class A 在航约 2–10 s、锚泊 3 min 一报）。
    public static let staleAfterSeconds = 180.0

    /// 外推到 `now` 的运动状态：按 SOG/COG 推算位置；位置时龄超过 `staleAfterSeconds` 或时龄为负（时基切换）返回 nil（审核 N-36）。
    public func motion(at now: Double) -> MotionState? {
        guard var m = motion else { return nil }
        let age = now - (lastPositionAt ?? lastSeen)
        guard age >= -1, age <= Self.staleAfterSeconds else { return nil }
        if age > 1, m.sogKnots > 0 {
            let d = Units.knotsToMps(m.sogKnots) * age, c = m.cogDeg * .pi / 180
            let p = LocalFrame(lat0: m.lat, lon0: m.lon).toLatLon(Vec2(d * sin(c), d * cos(c)))
            m.lat = p.lat; m.lon = p.lon
        }
        return m
    }
}

/// 本船的 AIS 静态报告（类型 5 / 24）合并结果，来自 VDO 或与本船 MMSI 相同的 VDM。
/// 尺寸是船上 AIS 自己 GNSS 天线到船体四边的距离（A/B/C/D）；吃水由船员手动录入，可能过期。
public struct OwnStatic: Sendable, Equatable, Codable {
    public var mmsi: Int
    public var name: String?
    public var callsign: String?
    public var imo: Int?
    public var shipType: Int?
    public var dims: ShipDimensions?
    /// 吃水（米）；0 = 未录入。
    public var draughtMetres: Double?
    public var destination: String?
    public var updatedAt: Double
    public init(mmsi: Int, name: String? = nil, callsign: String? = nil, imo: Int? = nil, shipType: Int? = nil,
                dims: ShipDimensions? = nil, draughtMetres: Double? = nil, destination: String? = nil, updatedAt: Double) {
        self.mmsi = mmsi; self.name = name; self.callsign = callsign; self.imo = imo; self.shipType = shipType
        self.dims = dims; self.draughtMetres = draughtMetres; self.destination = destination; self.updatedAt = updatedAt
    }
    /// 用于判断「内容是否变了」的签名（尺寸 + 吃水）。
    public var signature: String {
        let d = dims.map { "\(Int($0.toBow)),\(Int($0.toStern)),\(Int($0.toPort)),\(Int($0.toStarboard))" } ?? "-"
        return "\(mmsi)|\(d)|\(draughtMetres.map { String(format: "%.1f", $0) } ?? "-")"
    }
}

/// AIS 目标库：合并动态与静态报文、排除本船、按时龄过期。纯值类型，调用方串行持有。
public struct AISTargetStore: Sendable {
    public private(set) var targets: [Int: AISTarget] = [:]
    public var ownMMSI: Int?
    public var expirySeconds = 600.0
    public private(set) var ignoredOwnReports = 0
    /// 本船静态信息（收到本船类型 5 / 19 / 24 或 `$--SSD` / `$--VSD` 后即逐步充实）。
    public private(set) var ownStatic: OwnStatic?
    /// 最近收到的 AIS Type 14 安全广播电文（最多保留 20 条）。
    public private(set) var safetyMessages: [(mmsi: Int, text: String, at: Double)] = []
    private var pendingSSD: NMEAData.SSD?
    private var pendingVSD: NMEAData.VSD?

    public init(ownMMSI: Int? = nil) { self.ownMMSI = ownMMSI }

    /// 供 `OwnShipProfile` 使用的有效静态包（若 `$--SSD` / `$--VSD` 先于首条 `VDO` 到达，以 `mmsi = 0` 临时生效）。
    public var effectiveOwnStatic: OwnStatic? {
        if let o = ownStatic { return o }
        guard pendingSSD != nil || pendingVSD != nil else { return nil }
        var tmp = OwnStatic(mmsi: ownMMSI ?? 0, updatedAt: 0)
        if let s = pendingSSD { apply(ssd: s, to: &tmp) }
        if let v = pendingVSD { apply(vsd: v, to: &tmp) }
        return tmp
    }

    /// `fromOwnChannel` 表示来自 VDO（本船自身）；VDM 里 MMSI 与本船相同的也剔除。
    public mutating func ingest(_ msg: AISMessage, fromOwnChannel: Bool = false, at t: Double) {
        if fromOwnChannel && ownMMSI != msg.mmsi {
            let switched = ownMMSI != nil
            ownMMSI = msg.mmsi
            if switched { ownStatic = nil }
            // 收割此前可能已通过 VDM 入目标库的同 MMSI 静态信息，并立刻消除目标重影
            if let existing = targets.removeValue(forKey: msg.mmsi) {
                var o = ownStatic ?? OwnStatic(mmsi: msg.mmsi, updatedAt: t)
                o.name = existing.name ?? o.name
                o.shipType = existing.shipType ?? o.shipType
                o.dims = existing.dims ?? o.dims
                ownStatic = o
            }
            if let ps = pendingSSD {
                var o = ownStatic ?? OwnStatic(mmsi: msg.mmsi, updatedAt: t)
                apply(ssd: ps, to: &o); ownStatic = o; pendingSSD = nil
            }
            if let pv = pendingVSD {
                var o = ownStatic ?? OwnStatic(mmsi: msg.mmsi, updatedAt: t)
                apply(vsd: pv, to: &o); ownStatic = o; pendingVSD = nil
            }
        }
        if fromOwnChannel || msg.mmsi == ownMMSI { ignoredOwnReports += 1; mergeOwnStatic(msg, at: t); return }
        var tg = targets[msg.mmsi] ?? AISTarget(mmsi: msg.mmsi, lastSeen: t)
        tg.lastSeen = t
        switch msg {
        case .position(let p):
            tg.category = .vessel
            tg.isClassB = (p.type == 18)
            if let la = p.latitude, let lo = p.longitude {
                tg.lat = la; tg.lon = lo; tg.lastPositionAt = t
                tg.sogKnots = p.sogKnots; tg.cogDeg = p.cog
                tg.headingDeg = p.heading.map(Double.init)
                if let st = p.navStatus { tg.navStatus = st }
                if let s = p.sogKnots, s < 0.3 { tg.slowCount += 1 } else { tg.slowCount = 0 }
                Self.appendTrail(to: &tg, lat: la, lon: lo, at: t)
            }
        case .baseStation(let b):
            tg.category = .baseStation
            if let la = b.latitude, let lo = b.longitude {
                tg.lat = la; tg.lon = lo; tg.lastPositionAt = t
            }
            tg.name = tg.name ?? "基站 \(b.mmsi)"
        case .sarAircraft(let s):
            tg.category = .sarAircraft
            tg.altitudeMeters = s.altitudeMeters
            if let la = s.latitude, let lo = s.longitude {
                tg.lat = la; tg.lon = lo; tg.lastPositionAt = t
                tg.sogKnots = s.sogKnots.map(Double.init)
                tg.cogDeg = s.cog
                Self.appendTrail(to: &tg, lat: la, lon: lo, at: t)
            }
            tg.name = tg.name ?? "SAR \(s.mmsi)"
        case .safetyBroadcast(let txt):
            safetyMessages.append((mmsi: txt.mmsi, text: txt.text, at: t))
            if safetyMessages.count > 20 { safetyMessages.removeFirst(safetyMessages.count - 20) }
            return
        case .staticVoyage(let s):
            tg.category = .vessel
            tg.name = s.shipName.nonEmpty ?? tg.name
            tg.callsign = s.callsign.nonEmpty ?? tg.callsign
            tg.imo = s.imo > 0 ? s.imo : tg.imo
            tg.draughtMetres = s.draughtDecimetres > 0 ? Double(s.draughtDecimetres) / 10 : tg.draughtMetres
            tg.destination = s.destination.nonEmpty ?? tg.destination
            tg.shipType = s.shipType
            if s.lengthMetres != nil { tg.dims = ShipDimensions(toBow: Double(s.toBow), toStern: Double(s.toStern),
                                                                toPort: Double(s.toPort), toStarboard: Double(s.toStarboard)) }
        case .classBExtended(let e):
            tg.category = .vessel
            tg.isClassB = true
            let p = e.position
            if let la = p.latitude, let lo = p.longitude {
                tg.lat = la; tg.lon = lo; tg.lastPositionAt = t
                tg.sogKnots = p.sogKnots; tg.cogDeg = p.cog
                tg.headingDeg = p.heading.map(Double.init)
                Self.appendTrail(to: &tg, lat: la, lon: lo, at: t)
            }
            tg.name = e.shipName.nonEmpty ?? tg.name
            tg.shipType = e.shipType
            if e.lengthMetres != nil, e.beamMetres != nil {
                tg.dims = ShipDimensions(toBow: Double(e.toBow), toStern: Double(e.toStern),
                                         toPort: Double(e.toPort), toStarboard: Double(e.toStarboard))
            }
        case .aton(let a):
            tg.category = .aton
            tg.atonType = a.atonType
            tg.virtualAton = a.virtualAton
            tg.offPosition = a.offPosition
            tg.name = a.name.nonEmpty ?? tg.name ?? "航标 \(a.mmsi)"
            if let la = a.latitude, let lo = a.longitude {
                tg.lat = la; tg.lon = lo; tg.lastPositionAt = t
            }
            if a.toBow + a.toStern > 0, a.toPort + a.toStarboard > 0 {
                tg.dims = ShipDimensions(toBow: Double(a.toBow), toStern: Double(a.toStern),
                                         toPort: Double(a.toPort), toStarboard: Double(a.toStarboard))
            }
        case .classBStatic(let b):
            tg.category = .vessel
            tg.isClassB = true
            if let n = b.shipName?.nonEmpty { tg.name = n }
            if let c = b.callsign?.nonEmpty { tg.callsign = c }
            if let ty = b.shipType { tg.shipType = ty }
            if let bow = b.toBow, let st = b.toStern, let po = b.toPort, let sb = b.toStarboard, bow + st > 0 {
                tg.dims = ShipDimensions(toBow: Double(bow), toStern: Double(st), toPort: Double(po), toStarboard: Double(sb))
            }
        case .longRange(let l):
            tg.category = .vessel
            if tg.lastPositionAt == nil, let la = l.latitude, let lo = l.longitude {
                tg.lat = la; tg.lon = lo; tg.lastPositionAt = t
            }
        }
        targets[msg.mmsi] = tg
    }

    private static func appendTrail(to tg: inout AISTarget, lat: Double, lon: Double, at t: Double) {
        if let last = tg.trail.last {
            let d = Geo.distanceMeters(last.lat, last.lon, lat, lon)
            guard d >= 40 || (t - last.t) >= 60 else { return }
        }
        tg.trail.append(TargetTrailPoint(lat: lat, lon: lon, t: t))
        if tg.trail.count > 30 { tg.trail.removeFirst(tg.trail.count - 30) }
    }

    private mutating func mergeOwnStatic(_ msg: AISMessage, at t: Double) {
        var o = ownStatic?.mmsi == msg.mmsi ? ownStatic! : OwnStatic(mmsi: msg.mmsi, updatedAt: t)
        switch msg {
        case .staticVoyage(let v):
            o.name = v.shipName.nonEmpty ?? o.name
            o.callsign = v.callsign.nonEmpty ?? o.callsign
            o.imo = v.imo > 0 ? v.imo : o.imo
            o.shipType = v.shipType
            if v.lengthMetres != nil, v.beamMetres != nil {
                o.dims = ShipDimensions(toBow: Double(v.toBow), toStern: Double(v.toStern), toPort: Double(v.toPort), toStarboard: Double(v.toStarboard))
            }
            o.draughtMetres = v.draughtDecimetres > 0 ? Double(v.draughtDecimetres) / 10 : nil
            o.destination = v.destination.nonEmpty ?? o.destination
        case .classBExtended(let e):
            o.name = e.shipName.nonEmpty ?? o.name
            o.shipType = e.shipType
            if e.lengthMetres != nil, e.beamMetres != nil {
                o.dims = ShipDimensions(toBow: Double(e.toBow), toStern: Double(e.toStern),
                                        toPort: Double(e.toPort), toStarboard: Double(e.toStarboard))
            }
        case .classBStatic(let b):
            if let n = b.shipName?.nonEmpty { o.name = n }
            if let c = b.callsign?.nonEmpty { o.callsign = c }
            if let ty = b.shipType { o.shipType = ty }
            if let bow = b.toBow, let st = b.toStern, let po = b.toPort, let sb = b.toStarboard, bow + st > 0, po + sb > 0 {
                o.dims = ShipDimensions(toBow: Double(bow), toStern: Double(st), toPort: Double(po), toStarboard: Double(sb))
            }
        default: return
        }
        o.updatedAt = t
        ownStatic = o
    }

    /// 合并 `$--SSD`（响应 `$ECAIQ,SSD` 获得的船名、呼号、A/B/C/D 尺寸）。
    public mutating func ingest(ssd: NMEAData.SSD, at t: Double) {
        if let mmsi = ownMMSI {
            var o = ownStatic?.mmsi == mmsi ? ownStatic! : OwnStatic(mmsi: mmsi, updatedAt: t)
            apply(ssd: ssd, to: &o); o.updatedAt = t; ownStatic = o
        } else {
            pendingSSD = ssd
        }
    }

    /// 合并 `$--VSD`（响应 `$ECAIQ,VSD` 获得的吃水、船型、目的港）。
    public mutating func ingest(vsd: NMEAData.VSD, at t: Double) {
        if let mmsi = ownMMSI {
            var o = ownStatic?.mmsi == mmsi ? ownStatic! : OwnStatic(mmsi: mmsi, updatedAt: t)
            apply(vsd: vsd, to: &o); o.updatedAt = t; ownStatic = o
        } else {
            pendingVSD = vsd
        }
    }

    private func apply(ssd: NMEAData.SSD, to o: inout OwnStatic) {
        o.callsign = ssd.callsign ?? o.callsign
        o.name = ssd.shipName ?? o.name
        o.dims = ssd.dims ?? o.dims
    }

    private func apply(vsd: NMEAData.VSD, to o: inout OwnStatic) {
        o.shipType = vsd.shipType ?? o.shipType
        o.draughtMetres = vsd.draughtMetres ?? o.draughtMetres
        o.destination = vsd.destination ?? o.destination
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
        if t.navStatus == 5, (t.sogKnots ?? 0) < 1 { return true }   // 状态 5 但在航（SOG ≥ 1 kn）不得抑制（审核 N-37）
        if t.slowCount >= 3, let d = distanceToNearestBerthLine, d < 50 { return true }
        return false
    }

    /// 评估全部目标。`berthMode` 为真时对系泊目标只降等级（上限 `.safe`），不隐藏。
    public static func assess(own: MotionState, targets: [AISTarget], berthMode: Bool,
                              berthDistance: (AISTarget) -> Double? = { _ in nil },
                              config: CPAConfig = .init(), now: Double? = nil) -> [TargetAssessment] {
        targets.compactMap { t in
            // 给了 now：按时龄外推并剔除过期目标；运动未知 / 过期的目标不出评估（界面显示「未评估」）
            guard t.category == .vessel || t.category == .sarAircraft, let m = now.map({ t.motion(at: $0) }) ?? t.motion else { return nil }
            let r = CPA.compute(own: own, target: m, config: config)
            let raw = CPA.level(r, config: config)
            let moored = berthMode && isMoored(t, distanceToNearestBerthLine: berthDistance(t))
            let shown = moored ? min(raw, .safe) : raw
            return TargetAssessment(mmsi: t.mmsi, cpa: r, rawLevel: raw, level: shown, suppressedAsMoored: moored && raw > .safe)
        }
    }
}
