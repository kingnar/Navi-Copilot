import Foundation

/// 本船图形（艏向线、航迹矢量、首中尾矢量、支点）的纯逻辑生成器：输出 ENU 米坐标的线 / 点，App 只做坐标转换与着色。
/// 行为参数依据见 SPEC §4.2；默认值均未经实录标定。
public enum OwnShipMode: String, Sendable, Equatable { case navigation, berthing }

public struct OwnShipDisplayPrefs: Sendable, Equatable {
    /// 航迹 / 首中尾矢量时间（分钟）。常用档 1 / 3 / 6 / 12 / 30。
    public var vectorMinutes: Double = 6
    /// 强制直线矢量（强漂移、低速时 ROT 弯曲易误导）；只影响航迹矢量，不影响首中尾预测弧线。
    public var straightVector = false
    public var showHeadingLine = true
    /// 侧艏向线相对角（度）：nil = 关；常用 3 / 5 / 10。
    public var sideHeadingDeg: Double?
    /// 船中横线：nil = 随模式（助泊开、航行关）。
    public var beamLine: Bool?
    public var showTicks = true
    public init() {}
    public static let minuteChoices: [Double] = [1, 3, 6, 12, 30]
}

public struct OwnShipItem: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case hull, heading, side, beam
        case cog, trend, tick, tickMajor            // 航迹矢量：实线 / 趋势淡点 / 刻度 / 粗刻度
        case vec, vtick, vdot                       // 首中尾：预测弧线与箭头 / 30 s 刻度 / 起点圆点
        case pivot, pivotCross
    }
    public var kind: Kind
    /// ENU 米，相对天线；hull 为多边形环（不重复首点），pivot / vdot 为单点。
    public var points: [Vec2]
    /// 趋势（heading / cog）或该点横向侧（vec / vdot）。
    public var side: TrendSide
    public var strong: Bool
    /// vec / vtick / vdot：bow | mid | stern。
    public var tag: String?
}

public struct PivotInfo: Sendable, Equatable {
    /// 相对天线的 ENU 位置（落在船体中心线上）。
    public var offset: Vec2
    /// 船体系纵向位置（相对天线，向前为正）。
    public var bodyX: Double
    /// 距船首的纵向距离（m）：> 0 = 在船首之后，< 0 = 在船首之前（船外）。
    public var aftOfBow: Double?
    /// 距船长百分比（自船首向船尾，0 = 船首，100 = 船尾），有尺寸时给出。
    public var percentFromBow: Double?
}

public enum StraightReason: String, Sendable, Equatable {
    case userPreference, rotStale, rotUnknown, fastTurn, belowThreshold
}

public enum ConningSource: String, Sendable, Equatable { case midships, antenna }

public struct OwnShipGraphicsInput: Sendable {
    public var sogKnots: Double
    public var cogDeg: Double
    /// nil = 艏向未知或过期（不画船体与艏向线，航迹矢量退回天线 / COG）。
    public var headingDeg: Double?
    /// 已通过新鲜度与 ±127 检查的 ROT（°/min）；nil = 无。
    public var rotDegPerMin: Double?
    /// ROT 时龄（秒）；nil = 未知，按过期处理（保守）。
    public var rotAgeSeconds: Double?
    /// ±127：快速转向无定量。
    public var rotFastTurn = false
    public var dims: ShipDimensions?
    public var mode: OwnShipMode
    public var trend: MotionTrend
    public var prefs: OwnShipDisplayPrefs
    /// 屏幕每点对应的米数（用于刻度与箭头的屏幕尺寸）；nil / 非正 = 用保守默认。
    public var metersPerPoint: Double?
    /// 首中尾弧线用的冻结运动学（每 1 s 由调用方刷新一次，防 10 Hz 抖动）；nil = 用当前运动学。起点始终取当前帧。
    public var frozenVectorKinematics: ShipKinematics?
    public init(sogKnots: Double, cogDeg: Double, headingDeg: Double?, rotDegPerMin: Double?, rotAgeSeconds: Double?,
                rotFastTurn: Bool = false, dims: ShipDimensions?, mode: OwnShipMode, trend: MotionTrend,
                prefs: OwnShipDisplayPrefs, metersPerPoint: Double? = nil, frozenVectorKinematics: ShipKinematics? = nil) {
        self.sogKnots = sogKnots; self.cogDeg = cogDeg; self.headingDeg = headingDeg
        self.rotDegPerMin = rotDegPerMin; self.rotAgeSeconds = rotAgeSeconds; self.rotFastTurn = rotFastTurn
        self.dims = dims; self.mode = mode; self.trend = trend; self.prefs = prefs
        self.metersPerPoint = metersPerPoint; self.frozenVectorKinematics = frozenVectorKinematics
    }
}

public struct OwnShipGraphics: Sendable {
    public var items: [OwnShipItem] = []
    public var conning = Vec2(0, 0)
    public var conningSource: ConningSource = .antenna
    /// 航迹矢量是否按 ROT 弯曲。
    public var curved = false
    /// 不弯曲时的原因（用户偏好 / ROT 过旧 / 无 ROT / 快速转向 / 低于阈值）；弯曲时为 nil。
    public var straightReason: StraightReason?
    public var pivot: PivotInfo?
    public var vectorSeconds: Double = 0
    /// 本帧用于首中尾弧线的运动学（调用方据此决定是否刷新冻结值）。
    public var vectorKinematics: ShipKinematics?
    /// 是否生成了首中尾矢量。
    public var hasBodyVectors = false

    // MARK: 常量（SPEC §4.2；均为未经实录标定的默认值，理由见 SPEC）

    /// 艏向线固定长度：2 海里。
    public static let headingLineMetres = 2 * Units.metresPerNauticalMile
    /// ROT 时龄上限：超过则矢量改直线（CaptMate 与 SEAiq 同类做法）。
    public static let rotMaxAgeSeconds = 15.0
    /// 弯曲矢量实线最多转过的角度；淡点趋势最多转过的角度。
    public static let solidTurnLimitDeg = 90.0, trendTurnLimitDeg = 135.0
    /// 刻度间隔：航行 1 min，助泊 30 s；粗刻度每 6 min。
    public static let navTickSeconds = 60.0, berthTickSeconds = 30.0, majorTickSeconds = 360.0
    /// 速度阈值：航行 0.15 kn；助泊 0.02 m/s（爬行速度也要看得见）。
    public static let navMinSogKnots = 0.15, berthMinSpeed = 0.02
    /// 首中尾矢量横向速度死区（m/s）与支点显示范围（倍 max(船长, 60 m)）。
    public static let lateralDeadband = ShipVectors.lateralDeadband
    public static let pivotRangeFactor = 2.0
    public static let tickHalfPoints = 5.0, barbSizePoints = 10.0

    /// ROT 门槛：时龄 ≤ 15 s 且有定量值才可用于弯曲 / 首中尾 / 支点。
    public static func usableROT(_ rot: Double?, ageSeconds: Double?) -> Double? {
        guard let r = rot, let a = ageSeconds, a <= rotMaxAgeSeconds else { return nil }
        return r
    }

    // MARK: 生成

    public static func make(_ inp: OwnShipGraphicsInput) -> OwnShipGraphics {
        var g = OwnShipGraphics()
        let mpp = (inp.metersPerPoint ?? 0) > 0 ? inp.metersPerPoint! : 1.0
        let rotOK = usableROT(inp.rotDegPerMin, ageSeconds: inp.rotAgeSeconds)
        let berth = inp.mode == .berthing
        let T = inp.prefs.vectorMinutes * 60
        g.vectorSeconds = T

        let sogMps = inp.sogKnots * Units.mpsPerKnot
        let hdg = inp.headingDeg
        let dims = (inp.dims?.isValid == true) ? inp.dims : nil

        // 参考点（操纵位置）：有尺寸与艏向 → 船中心；否则退回天线
        var xC = 0.0, yC = 0.0
        if let d = dims, hdg != nil {
            xC = (d.toBow - d.toStern) / 2; yC = (d.toStarboard - d.toPort) / 2
            g.conningSource = .midships
        }
        let psiDeg = hdg ?? inp.cogDeg
        let kinCur = ShipKinematics(sogKnots: inp.sogKnots, cogDeg: inp.cogDeg, headingDeg: psiDeg, rotDegPerMin: rotOK)
        g.conning = hdg == nil ? Vec2(0, 0) : kinCur.offset(x: xC, y: yC)

        // 趋势着色
        let side = inp.trend.side, strong = inp.trend.strong

        // 船体 + 艏向线 + 侧艏向线 + 横线
        if let h = hdg {
            if let d = dims {
                g.items.append(OwnShipItem(kind: .hull, points: ShipGeometry.hull(ref: Vec2(0, 0), headingDeg: h, dims: d), side: .steady, strong: false, tag: nil))
            }
            let hr = h * .pi / 180
            if inp.prefs.showHeadingLine {
                g.items.append(OwnShipItem(kind: .heading, points: [g.conning, g.conning + Vec2(sin(hr), cos(hr)) * headingLineMetres], side: side, strong: strong, tag: nil))
            }
            if let a = inp.prefs.sideHeadingDeg {
                for sgn in [-1.0, 1.0] {
                    let b = hr + sgn * a * .pi / 180
                    g.items.append(OwnShipItem(kind: .side, points: [g.conning, g.conning + Vec2(sin(b), cos(b)) * headingLineMetres], side: .steady, strong: false, tag: nil))
                }
            }
            if inp.prefs.beamLine ?? berth {
                let half = max(2 * (dims?.length ?? 100), 100)
                let p = Vec2(sin(hr + .pi / 2), cos(hr + .pi / 2)) * half
                g.items.append(OwnShipItem(kind: .beam, points: [g.conning - p, g.conning + p], side: .steady, strong: false, tag: nil))
            }
        }

        // 航迹矢量：是否弯曲
        let turning = inp.trend.fromTurn && rotOK != nil
        if inp.prefs.straightVector { g.straightReason = .userPreference }
        else if inp.rotFastTurn { g.straightReason = .fastTurn }
        else if inp.rotDegPerMin == nil { g.straightReason = .rotUnknown }
        else if rotOK == nil { g.straightReason = .rotStale }
        else if !turning { g.straightReason = .belowThreshold }
        g.curved = turning && !inp.prefs.straightVector && g.straightReason == nil
        if g.curved { g.straightReason = nil }

        // 航迹矢量参考系：弯曲用 ROT，直线 r = 0；艏向未知时以 COG 为「艏向」（Prediction.arc 语义）
        let rTrack = g.curved ? rotOK : nil
        let kinTrack: ShipKinematics
        if hdg != nil { kinTrack = ShipKinematics(sogKnots: inp.sogKnots, cogDeg: inp.cogDeg, headingDeg: psiDeg, rotDegPerMin: rTrack) }
        else { kinTrack = ShipKinematics(u: sogMps, v: 0, r: (rTrack ?? 0) * .pi / 10800, psi: inp.cogDeg * .pi / 180) }

        let showTrack = berth ? (kinTrack.velocity(x: xC, y: yC).length >= berthMinSpeed || g.curved)
                              : (inp.sogKnots >= navMinSogKnots || g.curved)
        if showTrack, T > 0 {
            appendTrack(&g, kin: kinTrack, x: xC, y: yC, T: T, tick: berth ? berthTickSeconds : navTickSeconds,
                        side: side, strong: strong, mpp: mpp, ticks: inp.prefs.showTicks)
        }

        // 助泊：首中尾预测弧线（有旋转趋势且有 ROT、艏向、尺寸）
        if berth, let d = dims, let h = hdg, inp.trend.fromTurn, rotOK != nil, T > 0 {
            let kinNow = ShipKinematics(sogKnots: inp.sogKnots, cogDeg: inp.cogDeg, headingDeg: h, rotDegPerMin: rotOK)
            let frozen = inp.frozenVectorKinematics ?? kinNow
            g.vectorKinematics = kinNow
            g.hasBodyVectors = true
            appendBodyVectors(&g, now: kinNow, frozen: frozen, dims: d, T: T, mpp: mpp, ticks: inp.prefs.showTicks)
            // 支点：x = −v / r，限 ±2×max(船长, 60 m)
            if let px = frozen.pivotX, abs(px) <= pivotRangeFactor * max(d.length, 60) {
                let pxNow = kinNow.pivotX ?? px
                let off = kinNow.offset(x: pxNow, y: yC)
                let r = 6.0 * mpp
                g.items.append(OwnShipItem(kind: .pivot, points: [off], side: .steady, strong: false, tag: nil))
                g.items.append(OwnShipItem(kind: .pivotCross, points: [off + Vec2(-r * 1.5, 0), off + Vec2(r * 1.5, 0)], side: .steady, strong: false, tag: nil))
                g.items.append(OwnShipItem(kind: .pivotCross, points: [off + Vec2(0, -r * 1.5), off + Vec2(0, r * 1.5)], side: .steady, strong: false, tag: nil))
                let aft = d.toBow - pxNow
                g.pivot = PivotInfo(offset: off, bodyX: pxNow, aftOfBow: aft, percentFromBow: d.length > 0 ? aft / d.length * 100 : nil)
            }
        }
        return g
    }

    // MARK: 内部

    /// 趋势方向的单侧倒钩（线端箭头）；平稳时不画。
    private static func barbPoints(end: Vec2, dir: Vec2, length: Double, side: TrendSide) -> [Vec2]? {
        guard side != .steady, dir.length > 1e-9 else { return nil }
        let d = Vec2(dir.e / dir.length, dir.n / dir.length)
        let a = 150.0 * .pi / 180 * (side == .starboard ? 1.0 : -1.0)
        let back = Vec2(d.e * cos(a) - d.n * sin(a), d.e * sin(a) + d.n * cos(a))
        return [end, end + back * length]
    }

    private static func tickSegment(at p: Vec2, dir: Vec2, half: Double) -> [Vec2]? {
        guard dir.length > 1e-9 else { return nil }
        let d = Vec2(dir.e / dir.length, dir.n / dir.length)
        let n = Vec2(-d.n, d.e) * half
        return [p - n, p + n]
    }

    private static func sampleTimes(upTo t: Double) -> [Double] {
        let n = max(2, min(160, Int((t / 5).rounded(.up))))
        return (0...n).map { t * Double($0) / Double(n) }
    }

    private static func appendTrack(_ g: inout OwnShipGraphics, kin: ShipKinematics, x: Double, y: Double, T: Double, tick: Double,
                                    side: TrendSide, strong: Bool, mpp: Double, ticks: Bool) {
        let rAbs = abs(kin.r)
        let curved = rAbs > ShipKinematics.straightEpsilon
        var tSolid = T, tEnd = T
        if curved {
            let t90 = (solidTurnLimitDeg * .pi / 180) / rAbs
            tSolid = min(T, t90)
            tEnd = min(max(T, 0.5 * T + tSolid), (trendTurnLimitDeg * .pi / 180) / rAbs)
        }
        let o = g.conning
        func pos(_ t: Double) -> Vec2 { o + kin.displacement(ofBody: x, y: y, after: t) }
        let solid = sampleTimes(upTo: tSolid).map(pos)
        guard let last = solid.last, (last - o).length >= 1 else { return }
        g.items.append(OwnShipItem(kind: .cog, points: solid, side: side, strong: strong, tag: nil))
        if solid.count >= 2 {
            let dir = solid[solid.count - 1] - solid[solid.count - 2]
            if let b = barbPoints(end: last, dir: dir * -1, length: barbSizePoints * mpp, side: side) {
                g.items.append(OwnShipItem(kind: .cog, points: b, side: side, strong: strong, tag: nil))
            }
        }
        if curved, tEnd > tSolid + 1 {
            let tr = sampleTimes(upTo: tEnd - tSolid).map { pos(tSolid + $0) }
            g.items.append(OwnShipItem(kind: .trend, points: tr, side: .steady, strong: false, tag: nil))
        }
        if ticks {
            var t = tick
            while t < tSolid - 1e-6 {
                let p = pos(t)
                let dir = pos(t + 0.5) - pos(max(0, t - 0.5))
                if let seg = tickSegment(at: p, dir: dir, half: tickHalfPoints * mpp) {
                    let major = abs(t.truncatingRemainder(dividingBy: majorTickSeconds)) < 1e-6 || abs(t.truncatingRemainder(dividingBy: majorTickSeconds) - majorTickSeconds) < 1e-6
                    g.items.append(OwnShipItem(kind: major ? .tickMajor : .tick, points: seg, side: .steady, strong: false, tag: nil))
                }
                t += tick
            }
        }
    }

    private static func appendBodyVectors(_ g: inout OwnShipGraphics, now: ShipKinematics, frozen: ShipKinematics, dims: ShipDimensions,
                                          T: Double, mpp: Double, ticks: Bool) {
        let yC = (dims.toStarboard - dims.toPort) / 2
        let pts: [(String, Double)] = [("bow", dims.toBow), ("mid", (dims.toBow - dims.toStern) / 2), ("stern", -dims.toStern)]
        let rAbs = abs(frozen.r)
        let tLimit = rAbs > ShipKinematics.straightEpsilon ? (solidTurnLimitDeg * .pi / 180) / rAbs : Double.infinity
        let tEnd = min(T, tLimit)
        for (tag, x) in pts {
            let origin = now.offset(x: x, y: yC)                          // 起点跟随当前帧
            let pv = frozen.bodyVelocity(x: x, y: yC)
            let speed = frozen.velocity(x: x, y: yC).length
            let side: TrendSide = abs(pv.v) < lateralDeadband ? .steady : (pv.v > 0 ? .starboard : .port)
            g.items.append(OwnShipItem(kind: .vdot, points: [origin], side: side, strong: false, tag: tag))
            guard speed >= ShipVectors.speedDeadband else { continue }
            func pos(_ t: Double) -> Vec2 { origin + frozen.displacement(ofBody: x, y: yC, after: t) }
            let line = sampleTimes(upTo: tEnd).map(pos)
            guard let last = line.last, line.count >= 2, (last - origin).length >= 0.5 else { continue }
            g.items.append(OwnShipItem(kind: .vec, points: line, side: side, strong: false, tag: tag))
            let dir = line[line.count - 1] - line[line.count - 2]
            let bl = barbSizePoints * mpp
            for sgn in [-1.0, 1.0] {                                        // 两侧倒钩 = 箭头
                if let b = barbPoints(end: last, dir: dir * -1, length: bl, side: sgn > 0 ? .starboard : .port) {
                    g.items.append(OwnShipItem(kind: .vec, points: b, side: side, strong: false, tag: tag))
                }
            }
            if ticks {
                var t = berthTickSeconds
                while t < tEnd - 1e-6 {
                    if let seg = tickSegment(at: pos(t), dir: pos(t + 0.5) - pos(max(0, t - 0.5)), half: tickHalfPoints * mpp * 0.8) {
                        g.items.append(OwnShipItem(kind: .vtick, points: seg, side: side, strong: false, tag: tag))
                    }
                    t += berthTickSeconds
                }
            }
        }
    }
}
