import Foundation

/// 观测来源类别。决定新鲜度门槛与默认优先级。
public enum Origin: String, Sendable, CaseIterable {
    case gnss          // 插头 / 终端自带 GNSS 的 NMEA（RMC、GGA、VTG）
    case ownAIS        // 船上 AIS 的 VDO
    case nmeaHeading   // HDT / THS（陀螺或双天线）
    case terminalROT   // ROT 语句

    /// 高频源（NMEA）与 VDO 的新鲜度规则不同。
    var isVDO: Bool { self == .ownAIS }
}

public enum Quantity: String, Sendable, CaseIterable { case position, velocity, heading, rot }

public struct FusionConfig: Sendable {
    /// 默认启用 PPU / 终端高频真艏向（HDT / THS / 含磁差 HDG），优于 0.1–0.5 Hz 整度 VDO。
    public var useNMEAHeading = true
    /// 指定某量的唯一来源（nil = 自动）。
    public var pinned: [Quantity: Origin] = [:]
    /// 屏蔽船载 AIS（VDO）发出的坏艏向或坏 ROT（例如船上陀螺故障卡死 0°）。
    public var ignoreOwnAISHeading = false
    public var ignoreOwnAISROT = false
    /// PPU 航向传感器安装偏置（-180°...+180°），仅叠加到 `.nmeaHeading`。
    public var nmeaHeadingOffsetDeg = 0.0
    /// 强制使用派生计算（位置 OLS 速度 / 艏向卡尔曼 ROT）。
    public var preferDerivedVelocity = false
    public var preferDerivedROT = false
    public var kalman = HeadingKalman.Config()
    /// 每个数据源的固定链路延迟（秒，默认 0）：观测时刻 = 到达时刻 − 延迟（FMEA #6）。键为 `ingest` 的 source 名。
    public var sourceDelay: [String: Double] = [:]
    /// VDO 秒戳估时龄的上限（秒）；超过视为无法判断而不修正（秒戳只有 0–59，回绕不可分辨）。
    public var maxStampAge = 30.0
    /// 速度矢量低通平滑时间常数（秒，≤ 0 关闭）。
    public var velocitySmoothingTau = 1.5
    public init() {}
}

/// 新鲜度门槛（秒）。默认值未经实测，M1.5 后标定。
public enum Freshness {
    public static func threshold(isVDO: Bool, medianInterval: Double?) -> Double {
        if isVDO { return min(35, max(10, 3 * (medianInterval ?? 10))) }
        return min(5, max(1, 3 * (medianInterval ?? 1)))
    }

    /// 观测时刻晚于「现在」的容忍（秒）：跨源打戳 / 舍入误差。超过它说明时基被切换（回放 ↔ 实时、向后拖拽），观测不可信。
    public static let futureTolerance = 1.0

    /// 统一新鲜度判定：`age = now − 观测时刻`。
    /// 负时龄（观测来自「未来」）一律不算新鲜——回放日志时基与本机时钟混用时，旧数据否则会被当成新数据（审核 S0-1）。
    public static func isFresh(age: Double, isVDO: Bool, medianInterval: Double?) -> Bool {
        age >= -futureTolerance && age <= threshold(isVDO: isVDO, medianInterval: medianInterval)
    }
}

/// 某个量的当前取值。`fresh == false` 时仍给出最后一次的值，供界面灰显，但下游算法不得使用。
public struct Reading<Value: Sendable & Equatable>: Sendable, Equatable {
    public var value: Value
    public var origin: Origin
    public var source: String
    public var ageSeconds: Double
    public var fresh: Bool
}

public struct Position: Sendable, Equatable { public var latitude: Double; public var longitude: Double }
public struct Velocity: Sendable, Equatable { public var sogKnots: Double?; public var cogTrue: Double? }
public enum ROTStatus: Sendable, Equatable { case degPerMin(Double), fastTurn(rightTurn: Bool) }

public struct OwnShipSnapshot: Sendable, Equatable {
    public var position: Reading<Position>?
    public var velocity: Reading<Velocity>?
    /// 滤波并外推到快照时刻的艏向。
    public var heading: Reading<Double>?
    /// 滤波后的转首率；来源为 Kalman 的估计，origin 取决于输入。
    public var rot: Reading<ROTStatus>?
    public var rotSigmaDegPerMin: Double?
    /// 最新 GNSS 定位质量（如 `"RTK 固定"` / `"差分"` / `"单点"`）。
    public var gnssQuality: String?
    /// 最新新鲜 GNSS 与 AIS VDO 位置（供双天线体轴偏移实时估计）。
    public var latestGNSSPosition: Position?
    public var latestAISPosition: Position?
    /// 最新未进融合的磁航向参考（HDM，供监视页展示）。
    public var latestMagneticHeading: Double?
    /// 本机 UTC 墙钟与 ZDA UTC 偏差（秒）；超过 10 s 时自动停用 VDO 秒戳扣减并提示。
    public var clockSkewSeconds: Double?
    public var clockSkewWarning: Bool { (clockSkewSeconds ?? 0) > 10.0 }
    public init() {}
}

/// 本船数据融合：逐量选源 + 新鲜度 + 艏向/ROT 滤波。纯值类型，由调用方串行持有。
public struct OwnShipFusion: Sendable {
    private struct Track<V: Sendable & Equatable>: Sendable {
        var value: V; var t: Double; var source: String
        var intervals: [Double] = []
        mutating func update(_ v: V, t newT: Double, source s: String) {
            if newT > t { intervals.append(newT - t); if intervals.count > 8 { intervals.removeFirst() } }
            value = v; t = newT; source = s
        }
        var median: Double? {
            guard intervals.count >= 3 else { return nil }
            let s = intervals.sorted(); return s[s.count / 2]
        }
    }

    public var config: FusionConfig
    private var positions: [Origin: Track<Position>] = [:]
    private var velocities: [Origin: Track<Velocity>] = [:]
    private var headings: [Origin: Track<Double>] = [:]
    private var rots: [Origin: Track<ROTStatus>] = [:]
    private var kalman: HeadingKalman
    private var kalmanOrigin: Origin?
    private var kalmanSource = ""
    private var velocityFilters: [Origin: VelocityFilter] = [:]
    private var posOLS = PositionVelocityOLS()
    private var lastMagHeading: Double?
    private var lastMagHeadingAt: Double = -.infinity
    /// 磁航向参考值超过该时长不再显示，避免陈旧值被当作当前读数。
    public static let magneticHeadingMaxAge = 10.0
    private var lastGNSSQuality: String?
    private var lastClockSkewSeconds: Double?
    public private(set) var rejectedInvalid = 0

    public init(config: FusionConfig = .init()) {
        self.config = config
        self.kalman = HeadingKalman(config: config.kalman)
    }

    // MARK: 输入

    public mutating func ingest(_ d: NMEAData, source: String, at arrival: Double, utcNow: Double? = nil) {
        let t = arrival - max(0, config.sourceDelay[source] ?? 0)
        switch d {
        case .gga(let g):
            guard g.valid, let la = g.latitude, let lo = g.longitude else { rejectedInvalid += 1; return }
            lastGNSSQuality = g.qualityText
            put(&positions, .gnss, Position(latitude: la, longitude: lo), t, source)
            posOLS.add(lat: la, lon: lo, at: t)
        case .gns(let g):
            guard g.valid, let la = g.latitude, let lo = g.longitude else { rejectedInvalid += 1; return }
            lastGNSSQuality = g.qualityText
            put(&positions, .gnss, Position(latitude: la, longitude: lo), t, source)
            posOLS.add(lat: la, lon: lo, at: t)
        case .gll(let g):
            guard g.valid, let la = g.latitude, let lo = g.longitude else { rejectedInvalid += 1; return }
            put(&positions, .gnss, Position(latitude: la, longitude: lo), t, source)
            posOLS.add(lat: la, lon: lo, at: t)
        case .rmc(let r):
            guard r.valid, let la = r.latitude, let lo = r.longitude else { rejectedInvalid += 1; return }
            put(&positions, .gnss, Position(latitude: la, longitude: lo), t, source)
            posOLS.add(lat: la, lon: lo, at: t)
            putFilteredVelocity(origin: .gnss, sogKnots: r.sogKnots, cogTrue: r.cogTrue, t: t, source: source)
        case .vtg(let v):
            guard v.valid else { rejectedInvalid += 1; return }
            putFilteredVelocity(origin: .gnss, sogKnots: v.sogKnots, cogTrue: v.cogTrue, t: t, source: source)
        case .hdt(let h):
            guard let hd = h.headingTrue else { rejectedInvalid += 1; return }
            ingestHeading(hd, .nmeaHeading, source, t)
        case .ths(let h):
            guard h.valid, let hd = h.headingTrue else { rejectedInvalid += 1; return }
            ingestHeading(hd, .nmeaHeading, source, t)
        case .hdg(let h):
            // 仅当本句自带有效磁差时才换算真艏向；无磁差按磁航向隔离（FMEA #5）
            if let mh = h.magneticHeading { lastMagHeading = mh; lastMagHeadingAt = t }
            guard let hd = h.strictHeadingTrue else { rejectedInvalid += 1; return }
            ingestHeading(hd, .nmeaHeading, source, t)
        case .hdm(let h):
            // HDM 一律不入真艏向融合（FMEA #5），仅记录磁航向供监视页显示
            if let mh = h.magneticHeading { lastMagHeading = mh; lastMagHeadingAt = t }
        case .zda(let z):
            if let uNow = utcNow, let zUnix = z.unixSeconds {
                lastClockSkewSeconds = abs(uNow - zUnix)
            }
        case .vhw, .gst, .ssd, .vsd, .dpt, .dbt, .mwv, .rsa, .vbw:
            break    // 静态 / 精度 / 船桥辅助传感器由上层单独分流
        case .rot(let r):
            guard r.valid, let v = r.degPerMin else { rejectedInvalid += 1; return }
            put(&rots, .terminalROT, .degPerMin(v), t, source)
            if allowedHeadingOrigins.contains(kalmanOrigin ?? .ownAIS) {
                kalman.updateRate(degPerMin: v, sigmaDegPerMin: 0.5, at: t)
            }
        }
    }

    /// 本船 AIS（VDO）位置报告（类型 1/2/3/18）。不可用值不进融合。
    /// `utcNow`：到达时的 UTC 墙钟（自 1970 起的秒）。给出时用报文的 UTC 秒戳估计报告已「老」了多久并从观测时刻里扣掉；
    /// 回放等没有可信墙钟的场合传 nil。
    public mutating func ingest(ownAIS p: AISPosition, source: String, at arrival: Double, utcNow: Double? = nil) {
        let allowStampAge = (lastClockSkewSeconds ?? 0) <= 10.0
        let ageCorrection = allowStampAge ? Self.stampAge(second: p.second, utcNow: utcNow, limit: config.maxStampAge) : 0
        let t = arrival - max(0, config.sourceDelay[source] ?? 0) - ageCorrection
        if let la = p.latitude, let lo = p.longitude {
            put(&positions, .ownAIS, Position(latitude: la, longitude: lo), t, source)
        } else { rejectedInvalid += 1 }
        if p.sogKnots != nil || p.cog != nil {
            putFilteredVelocity(origin: .ownAIS, sogKnots: p.sogKnots, cogTrue: p.cog, t: t, source: source)
        }
        if let h = p.heading, !config.ignoreOwnAISHeading { ingestHeading(Double(h), .ownAIS, source, t) }
        guard !config.ignoreOwnAISROT else { rots[.ownAIS] = nil; return }
        switch p.rotState {
        case .normal:
            if let r = p.rotDegPerMin {
                put(&rots, .ownAIS, .degPerMin(r), t, source)
                if kalmanOrigin == .ownAIS { kalman.updateRate(degPerMin: r, sigmaDegPerMin: max(2, 0.1 * abs(r)), at: t) }
            }
        case .fastTurnUnquantified(let right):
            put(&rots, .ownAIS, .fastTurn(rightTurn: right), t, source)
        case .unavailable:
            rots[.ownAIS] = nil
        }
    }

    // MARK: 输出

    public func snapshot(at now: Double) -> OwnShipSnapshot {
        var s = OwnShipSnapshot()
        s.position = pick(positions, .position, now)
        let magAge = now - lastMagHeadingAt
        s.latestMagneticHeading = (magAge >= -Freshness.futureTolerance && magAge <= Self.magneticHeadingMaxAge) ? lastMagHeading : nil
        s.clockSkewSeconds = lastClockSkewSeconds
        if s.position?.origin == .gnss { s.gnssQuality = lastGNSSQuality }
        if let gp = positions[.gnss], Freshness.isFresh(age: now - gp.t, isVDO: false, medianInterval: gp.median) {
            s.latestGNSSPosition = gp.value
        }
        if let ap = positions[.ownAIS], Freshness.isFresh(age: now - ap.t, isVDO: true, medianInterval: ap.median) {
            s.latestAISPosition = ap.value
        }

        if !config.preferDerivedVelocity, let v = pick(velocities, .velocity, now), v.fresh {
            s.velocity = v
        } else if let gp = s.position, gp.origin == .gnss, gp.fresh, let ols = posOLS.estimate(at: now) {
            s.velocity = Reading(value: Velocity(sogKnots: ols.sogKnots, cogTrue: ols.cogTrue),
                                 origin: .gnss, source: "\(gp.source)(OLS)", ageSeconds: gp.ageSeconds, fresh: true)
        } else if !config.preferDerivedVelocity {
            s.velocity = pick(velocities, .velocity, now)
        }

        if let hOrigin = kalmanOrigin, kalman.initialized, let tr = headings[hOrigin] {
            let age = now - tr.t
            let fresh = Freshness.isFresh(age: age, isVDO: hOrigin.isVDO, medianInterval: tr.median)
            s.heading = Reading(value: kalman.headingExtrapolated(to: fresh ? now : tr.t), origin: hOrigin, source: tr.source,
                                ageSeconds: age, fresh: fresh)
        }
        // ROT：优先终端 ROT 语句（除非要求强制派生）；VDO 的 ±127 / 无值时不给定量；都没有则用滤波估计（仅当艏向新鲜）。
        if !config.preferDerivedROT, let r = pick(rots, .rot, now), r.fresh, case .degPerMin = r.value {
            s.rot = r
            s.rotSigmaDegPerMin = kalman.initialized ? kalman.rateSigmaDegPerMin : nil
        } else if !config.preferDerivedROT, let r = pick(rots, .rot, now), r.fresh, case .fastTurn = r.value {
            s.rot = r
        } else if let h = s.heading, h.fresh, kalman.initialized {
            s.rot = Reading(value: .degPerMin(kalman.rateDegPerMin), origin: h.origin, source: h.source,
                            ageSeconds: h.ageSeconds, fresh: true)
            s.rotSigmaDegPerMin = kalman.rateSigmaDegPerMin
        }
        return s
    }

    // MARK: 源间交叉校验

    public enum CrossCheckIssue: Sendable, Equatable {
        /// GNSS 与本船 AIS 位置相差（米）。
        case positionMismatch(meters: Double)
        /// 终端 / 陀螺艏向与 VDO 艏向相差（度）；> 30° 时多半是航向偏置没设。
        case headingMismatch(degrees: Double)
    }

    /// 两个源都新鲜时才比对；任何一个过期都不报（避免拿旧值误报）。阈值为默认值，M1.5 后标定。
    public func crossCheck(at now: Double, positionLimitMeters: Double = 100, headingLimitDeg: Double = 5) -> [CrossCheckIssue] {
        var out: [CrossCheckIssue] = []
        func fresh<V>(_ tr: Track<V>?, _ o: Origin) -> Bool {
            guard let tr else { return false }
            return Freshness.isFresh(age: now - tr.t, isVDO: o.isVDO, medianInterval: tr.median)
        }
        if let g = positions[.gnss], let a = positions[.ownAIS], fresh(g, .gnss), fresh(a, .ownAIS) {
            let r = 6_371_000.0, rad = Double.pi / 180
            let dy = (a.value.latitude - g.value.latitude) * rad * r
            let dx = (a.value.longitude - g.value.longitude) * rad * r * cos(g.value.latitude * rad)
            let d = (dx * dx + dy * dy).squareRoot()
            if d > positionLimitMeters { out.append(.positionMismatch(meters: d)) }
        }
        if let n = headings[.nmeaHeading], let a = headings[.ownAIS], fresh(n, .nmeaHeading), fresh(a, .ownAIS) {
            var d = abs(n.value - a.value).truncatingRemainder(dividingBy: 360); if d > 180 { d = 360 - d }
            if d > headingLimitDeg { out.append(.headingMismatch(degrees: d)) }
        }
        return out
    }

    // MARK: 内部

    /// UTC 秒戳 → 报告时龄（秒）。秒戳不可用（≥60）、无墙钟、或差值超过 limit 时返回 0（不修正）。
    static func stampAge(second: Int, utcNow: Double?, limit: Double) -> Double {
        guard let u = utcNow, (0..<60).contains(second) else { return 0 }
        var age = (u.truncatingRemainder(dividingBy: 60)) - Double(second)
        if age < 0 { age += 60 }
        // 报告的秒戳取整，真实时刻在 [second, second+1)，故时龄在 (age-1, age]；取中值更不偏
        age = max(0, age - 0.5)
        return age <= limit ? age : 0
    }

    private var allowedHeadingOrigins: [Origin] {
        var list: [Origin] = []
        if config.useNMEAHeading { list.append(.nmeaHeading) }
        if !config.ignoreOwnAISHeading { list.append(.ownAIS) }
        return list
    }

    private mutating func ingestHeading(_ h: Double, _ o: Origin, _ source: String, _ t: Double) {
        if let last = headings[o]?.t, t < last { return }      // 乱序旧数据不得覆盖较新观测
        let adjusted: Double
        if o == .nmeaHeading {
            var v = (h + config.nmeaHeadingOffsetDeg).truncatingRemainder(dividingBy: 360)
            if v < 0 { v += 360 }
            adjusted = v
        } else {
            adjusted = h
        }
        put(&headings, o, adjusted, t, source)          // 先记录，供源间比对；是否进融合由下面的白名单决定
        guard allowedHeadingOrigins.contains(o) || config.pinned[.heading] == o else { return }
        // 滤波器跟随当前选中的艏向来源；来源切换时重置。
        let chosen = chooseHeadingOrigin(at: t)
        if chosen != kalmanOrigin { kalman = HeadingKalman(config: config.kalman); kalmanOrigin = chosen }
        if chosen == o { kalman.updateHeading(adjusted, at: t) }
    }

    private func chooseHeadingOrigin(at t: Double) -> Origin? {
        let order: [Origin] = config.pinned[.heading].map { [$0] } ?? allowedHeadingOrigins
        for o in order {
            if let tr = headings[o], t - tr.t <= Freshness.threshold(isVDO: o.isVDO, medianInterval: tr.median) { return o }
        }
        return order.first(where: { headings[$0] != nil })
    }

    private func priority(_ q: Quantity) -> [Origin] {
        if let p = config.pinned[q] { return [p] }
        switch q {
        case .position, .velocity: return [.gnss, .ownAIS]
        case .heading: return allowedHeadingOrigins
        case .rot: return config.ignoreOwnAISROT ? [.terminalROT] : [.terminalROT, .ownAIS]
        }
    }

    private mutating func putFilteredVelocity(origin: Origin, sogKnots: Double?, cogTrue: Double?, t: Double, source: String) {
        var vf = velocityFilters[origin] ?? VelocityFilter(tauSeconds: config.velocitySmoothingTau)
        vf.tauSeconds = config.velocitySmoothingTau
        let res = vf.update(sogKnots: sogKnots, cogDeg: cogTrue, at: t)
        velocityFilters[origin] = vf
        guard res.sogKnots != nil else { return }
        put(&velocities, origin, Velocity(sogKnots: res.sogKnots, cogTrue: res.cogDeg), t, source)
    }

    private func put<V>(_ dict: inout [Origin: Track<V>], _ o: Origin, _ v: V, _ t: Double, _ source: String) {
        if var tr = dict[o] { if t < tr.t { return }; tr.update(v, t: t, source: source); dict[o] = tr }
        else { dict[o] = Track(value: v, t: t, source: source) }
    }

    private func pick<V>(_ dict: [Origin: Track<V>], _ q: Quantity, _ now: Double) -> Reading<V>? {
        var stale: Reading<V>?
        for o in priority(q) {
            guard let tr = dict[o] else { continue }
            let age = now - tr.t
            let fresh = Freshness.isFresh(age: age, isVDO: o.isVDO, medianInterval: tr.median)
            let r = Reading(value: tr.value, origin: o, source: tr.source, ageSeconds: age, fresh: fresh)
            if fresh { return r }
            if stale == nil || age < stale!.ageSeconds { stale = r }
        }
        return stale
    }
}
