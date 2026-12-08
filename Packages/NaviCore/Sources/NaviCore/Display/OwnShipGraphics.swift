import Foundation

/// 本船图形（艏向线、航迹矢量、首中尾矢量、支点、预测轮廓）的纯逻辑生成器：输出 ENU 米坐标的线 / 面 / 点，App 只做坐标转换与着色。
/// 行为参数依据见 SPEC §4.2。
public enum OwnShipMode: String, Sendable, Equatable { case navigation, berthing }

/// 首中尾矢量显示模式：正交船体系分量（CaptMate 式，ROT=0 平行靠泊亦有效）或弯曲预测轨迹弧（SEAiq 式）。
public enum BodyVectorStyle: String, Sendable, CaseIterable {
    case orthogonalComponents
    case curvedPaths
}

public struct OwnShipDisplayPrefs: Sendable, Equatable {
    /// 航迹 / 首中尾矢量时间（分钟）。常用档 1 / 3 / 6 / 12 / 30。
    public var vectorMinutes: Double = 6
    /// 强制直线矢量（强漂移、低速时 ROT 弯曲易误导）；只影响航迹矢量。
    public var straightVector = false
    public var showHeadingLine = true
    /// 侧艏向线相对角（度）：nil = 关；常用 3 / 5 / 10。
    public var sideHeadingDeg: Double?
    /// 船中横线：nil = 随模式（助泊开、航行关）。
    public var beamLine: Bool?
    public var showTicks = true
    /// 首中尾矢量样式：默认正交分量（靠泊平行横移全程有效）。
    public var bodyVectorStyle: BodyVectorStyle = .orthogonalComponents
    /// 助泊 / 转向预测船体虚线轮廓（最多 4 艘，按船宽防重叠抽稀）。
    public var showPredOutlines = true
    public var predHorizonSeconds: Double = 120
    /// 仅海图层的帧间有界平滑外推（≤ 2.5 s）。
    public var smoothExtrapolate = true
    /// 扫海宽度（Swept Path 包络线与漂角）。
    public var showSweptPath = false
    /// 试验 ROT（°/min）；nil = 关闭；SOG ≥ 1 kn 时叠加橙色试验转向弧。
    public var trialRotDegPerMin: Double? = nil
    /// 本船等距圈间距（m，≤ 0 关闭）与圈数。
    public var rangeRingStepMeters: Double = 0
    public var rangeRingCount: Int = 3
    /// 靠泊关键点模式（15% 肩点 vs 矩形四角）。
    public var keyPointMode: KeyPointMode = .shoulder15
    public init() {}
    public static let minuteChoices: [Double] = [1, 3, 6, 12, 30]
}

public struct OwnShipItem: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case hull, hullLine, predHull, heading, side, beam
        case cog, trend, tick, tickMajor            // 航迹矢量：实线 / 趋势淡点 / 刻度 / 粗刻度
        case vec, vecLon, vtick, vdot, arrow        // 首中尾：横向矢量 / 纵向进退矢量 / 刻度 / 起点 / 实心三角箭头
        case pivot, pivotCross
        case sweptPort, sweptStbd, trialRot, rangeRing
    }
    public var kind: Kind
    /// ENU 米，相对天线；hull / arrow 为多边形环（不重复首点），hullLine / predHull 为闭合折线，pivot / vdot 为单点。
    public var points: [Vec2]
    /// 趋势或该点横向侧。
    public var side: TrendSide
    public var strong: Bool
    /// bow | mid | midLon | stern | cog。
    public var tag: String?
    /// 透明度（主要用于渐隐预测船体轮廓）。
    public var alpha: Double

    public init(kind: Kind, points: [Vec2], side: TrendSide, strong: Bool, tag: String?, alpha: Double = 1.0) {
        self.kind = kind; self.points = points; self.side = side; self.strong = strong; self.tag = tag; self.alpha = alpha
    }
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
    /// 当前海图视口半对角线地理跨度（米），用于艏向线直达屏幕边缘；nil = 兜底 2 nm。
    public var viewportSpanMeters: Double?
    /// 位置观测时龄（秒），> 6 s 时触发船体视觉陈旧灰显。
    public var positionAgeSeconds: Double?
    /// 弯曲轨迹弧模式用的冻结运动学（每 1 s 刷新一次）；nil = 用当前运动学。
    public var frozenVectorKinematics: ShipKinematics?

    public init(sogKnots: Double, cogDeg: Double, headingDeg: Double?, rotDegPerMin: Double?, rotAgeSeconds: Double?,
                rotFastTurn: Bool = false, dims: ShipDimensions?, mode: OwnShipMode, trend: MotionTrend,
                prefs: OwnShipDisplayPrefs, metersPerPoint: Double? = nil, viewportSpanMeters: Double? = nil,
                positionAgeSeconds: Double? = nil, frozenVectorKinematics: ShipKinematics? = nil) {
        self.sogKnots = sogKnots; self.cogDeg = cogDeg; self.headingDeg = headingDeg
        self.rotDegPerMin = rotDegPerMin; self.rotAgeSeconds = rotAgeSeconds; self.rotFastTurn = rotFastTurn
        self.dims = dims; self.mode = mode; self.trend = trend; self.prefs = prefs
        self.metersPerPoint = metersPerPoint; self.viewportSpanMeters = viewportSpanMeters
        self.positionAgeSeconds = positionAgeSeconds; self.frozenVectorKinematics = frozenVectorKinematics
    }
}

public struct OwnShipGraphics: Sendable {
    public var items: [OwnShipItem] = []
    public var conning = Vec2(0, 0)
    public var conningSource: ConningSource = .antenna
    /// 航迹矢量是否按 ROT 弯曲。
    public var curved = false
    /// 不弯曲时的原因；弯曲时为 nil。
    public var straightReason: StraightReason?
    public var pivot: PivotInfo?
    public var vectorSeconds: Double = 0
    public var vectorKinematics: ShipKinematics?
    public var hasBodyVectors = false
    /// 观测时龄 > 6 s 时为 true，海图船体灰显提示。
    public var staleVisual = false
    /// 扫海宽度结果（开启且满足速度时填充）。
    public var sweptPath: SweptPathResult?
    /// 试验 ROT 结果（开启且 SOG ≥ 1 kn 时填充）。
    public var trialROT: TrialROTResult?

    // MARK: 常量

    /// 艏向线最小长度：2 海里。
    public static let headingLineMetres = 2 * Units.metresPerNauticalMile
    /// ROT 时龄上限。
    public static let rotMaxAgeSeconds = 15.0
    /// 弯曲矢量实线最多转过的角度；淡点趋势最多转过的角度。
    public static let solidTurnLimitDeg = 90.0, trendTurnLimitDeg = 135.0
    /// 刻度间隔：航行 1 min，助泊 30 s；粗刻度每 6 min。
    public static let navTickSeconds = 60.0, berthTickSeconds = 30.0, majorTickSeconds = 360.0
    /// 速度阈值：航行 0.15 kn；助泊 0.02 m/s。
    public static let navMinSogKnots = 0.15, berthMinSpeed = 0.02
    /// 分量矢量死区：0.03 kn（≈ 0.0154 m/s）。
    public static let componentDeadbandMps = 0.03 * Units.mpsPerKnot
    public static let pivotRangeFactor = 2.0
    public static let tickHalfPoints = 4.5, minArrowShaftPoints = 4.0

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
        g.staleVisual = (inp.positionAgeSeconds ?? 0) > 6.0

        let sogMps = inp.sogKnots * Units.mpsPerKnot
        let hdg = inp.headingDeg
        let dims = (inp.dims?.isValid == true) ? inp.dims : nil

        var xC = 0.0, yC = 0.0
        if let d = dims, hdg != nil {
            xC = (d.toBow - d.toStern) / 2; yC = (d.toStarboard - d.toPort) / 2
            g.conningSource = .midships
        }
        let psiDeg = hdg ?? inp.cogDeg
        let kinCur = ShipKinematics(sogKnots: inp.sogKnots, cogDeg: inp.cogDeg, headingDeg: psiDeg, rotDegPerMin: rotOK)
        g.conning = hdg == nil ? Vec2(0, 0) : kinCur.offset(x: xC, y: yC)

        let side = inp.trend.side, strong = inp.trend.strong

        // 1. 船体 + 视口自适应艏向线 + 侧艏向线 + 正横线
        if let h = hdg {
            if let d = dims {
                let lenPt = d.length / mpp
                let poly: [Vec2]
                if lenPt >= 14.0 {
                    poly = ShipGeometry.pointedHull(ref: Vec2(0, 0), headingDeg: h, dims: d)
                } else {
                    poly = ShipGeometry.pointedIcon(ref: g.conning, headingDeg: h, lengthMeters: 16.0 * mpp, beamMeters: 7.0 * mpp)
                }
                g.items.append(OwnShipItem(kind: .hull, points: poly, side: .steady, strong: false, tag: nil))
                g.items.append(OwnShipItem(kind: .hullLine, points: poly + [poly[0]], side: .steady, strong: false, tag: nil))
            }
            let hr = h * .pi / 180
            let hdgLen = max((inp.viewportSpanMeters ?? 0) * 1.35, headingLineMetres)
            if inp.prefs.showHeadingLine {
                // 艏向线保持恒定实线，不随转向变红绿虚线，避免与 COG 矢量混淆
                g.items.append(OwnShipItem(kind: .heading, points: [g.conning, g.conning + Vec2(sin(hr), cos(hr)) * hdgLen], side: .steady, strong: false, tag: nil))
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

        // 2. 对地航迹预测矢量（COG）
        let turning = inp.trend.fromTurn && rotOK != nil
        if inp.prefs.straightVector { g.straightReason = .userPreference }
        else if inp.rotFastTurn { g.straightReason = .fastTurn }
        else if inp.rotDegPerMin == nil { g.straightReason = .rotUnknown }
        else if rotOK == nil { g.straightReason = .rotStale }
        else if !turning { g.straightReason = .belowThreshold }
        g.curved = turning && !inp.prefs.straightVector && g.straightReason == nil
        if g.curved { g.straightReason = nil }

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

        // 3. 助泊：船首 / 船中 / 船尾矢量 + 旋转支点
        if berth, let d = dims, let h = hdg, T > 0 {
            let kinNow = ShipKinematics(sogKnots: inp.sogKnots, cogDeg: inp.cogDeg, headingDeg: h, rotDegPerMin: rotOK)
            switch inp.prefs.bodyVectorStyle {
            case .orthogonalComponents:
                g.vectorKinematics = kinNow
                appendOrthogonalVectors(&g, kin: kinNow, dims: d, T: T, mpp: mpp, ticks: inp.prefs.showTicks)
            case .curvedPaths:
                if inp.trend.fromTurn, rotOK != nil {
                    let frozen = inp.frozenVectorKinematics ?? kinNow
                    g.vectorKinematics = kinNow
                    g.hasBodyVectors = true
                    appendCurvedBowStern(&g, now: kinNow, frozen: frozen, dims: d, T: T, mpp: mpp, ticks: inp.prefs.showTicks)
                }
            }
            if let r = rotOK, abs(r) >= 1.0, let px = kinNow.pivotX, abs(px) <= pivotRangeFactor * max(d.length, 60) {
                let off = kinNow.offset(x: px, y: yC)
                let cr = 6.0 * mpp
                g.items.append(OwnShipItem(kind: .pivot, points: [off], side: .steady, strong: false, tag: nil))
                g.items.append(OwnShipItem(kind: .pivotCross, points: [off + Vec2(-cr * 1.5, 0), off + Vec2(cr * 1.5, 0)], side: .steady, strong: false, tag: nil))
                g.items.append(OwnShipItem(kind: .pivotCross, points: [off + Vec2(0, -cr * 1.5), off + Vec2(0, cr * 1.5)], side: .steady, strong: false, tag: nil))
                let aft = d.toBow - px
                g.pivot = PivotInfo(offset: off, bodyX: px, aftOfBow: aft, percentFromBow: d.length > 0 ? aft / d.length * 100 : nil)
            }
        }

        // 4. 多艘防重叠预测船体轮廓（默认助泊或显著运动时开启，最多 4 艘渐隐虚线轮廓）
        if inp.prefs.showPredOutlines, berth, let d = dims, let h = hdg, !inp.rotFastTurn,
           inp.sogKnots >= 0.05 || abs(rotOK ?? 0) >= 1.5 {
            appendPredictedOutlines(&g, sogKnots: inp.sogKnots, cogDeg: inp.cogDeg, headingDeg: h, rotDegPerMin: rotOK,
                                    dims: d, horizon: inp.prefs.predHorizonSeconds)
        }

        // 5. 扫海宽度（Swept Path）、试验 ROT（Trial ROT）与等距圈（Range Rings）
        if inp.prefs.showSweptPath, let d = dims, let h = hdg,
           let sp = ManoeuvringAids.sweptPath(sogKnots: inp.sogKnots, cogDeg: inp.cogDeg, headingDeg: h, rotDegPerMin: rotOK, dims: d, horizonSeconds: min(360, T)) {
            g.sweptPath = sp
            g.items.append(OwnShipItem(kind: .sweptPort, points: sp.portBoundary, side: .port, strong: false, tag: "swept"))
            g.items.append(OwnShipItem(kind: .sweptStbd, points: sp.starboardBoundary, side: .starboard, strong: false, tag: "swept"))
        }
        if let tr = inp.prefs.trialRotDegPerMin, let h = hdg,
           let trial = ManoeuvringAids.trialROT(sogKnots: inp.sogKnots, cogDeg: inp.cogDeg, headingDeg: h, trialRotDegPerMin: tr, dims: dims, horizonSeconds: max(60, T)) {
            g.trialROT = trial
            g.items.append(OwnShipItem(kind: .trialRot, points: trial.path, side: .steady, strong: true, tag: "trial"))
        }
        if inp.prefs.rangeRingStepMeters > 0, inp.prefs.rangeRingCount > 0 {
            for ring in ManoeuvringAids.rangeRings(center: g.conning, stepMeters: inp.prefs.rangeRingStepMeters, count: inp.prefs.rangeRingCount) {
                g.items.append(OwnShipItem(kind: .rangeRing, points: ring.points, side: .steady, strong: false, tag: ring.label))
            }
        }
        return g
    }

    // MARK: 内部几何

    /// 闭合等腰实心三角形箭头多边形（方向与矢量末段一致，长度自适应短矢量）。
    private static func arrowPolygon(tip: Vec2, dir: Vec2, shaftLengthMeters: Double, mpp: Double) -> [Vec2]? {
        let lenPt = shaftLengthMeters / mpp
        guard lenPt >= minArrowShaftPoints, dir.length > 1e-9 else { return nil }
        let d = Vec2(dir.e / dir.length, dir.n / dir.length)
        let headLen = min(8.5, 0.42 * lenPt) * mpp
        let halfW = 0.45 * headLen
        let base = tip - d * headLen
        let n = Vec2(-d.n, d.e) * halfW
        return [tip, base + n, base - n]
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
        guard let last = solid.last, solid.count >= 2 else { return }
        let totalLen = zip(solid, solid.dropFirst()).reduce(0.0) { $0 + ($1.1 - $1.0).length }
        guard totalLen >= 1 else { return }
        g.items.append(OwnShipItem(kind: .cog, points: solid, side: side, strong: strong, tag: nil))
        let tipDir = solid[solid.count - 1] - solid[solid.count - 2]
        if let poly = arrowPolygon(tip: last, dir: tipDir, shaftLengthMeters: totalLen, mpp: mpp) {
            g.items.append(OwnShipItem(kind: .arrow, points: poly, side: side, strong: strong, tag: "cog"))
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

    /// 默认首/中/尾正交速度分量矢量：ROT=0 平行靠泊全程可用。
    private static func appendOrthogonalVectors(_ g: inout OwnShipGraphics, kin: ShipKinematics, dims: ShipDimensions,
                                                T: Double, mpp: Double, ticks: Bool) {
        let yC = (dims.toStarboard - dims.toPort) / 2
        let xMid = (dims.toBow - dims.toStern) / 2
        let psi = kin.psi
        let fwdDir = Vec2(sin(psi), cos(psi))
        let stbdDir = Vec2(sin(psi + .pi / 2), cos(psi + .pi / 2))

        // 1) 船首、船中、船尾横向分量
        let transPts: [(String, Double)] = [("bow", dims.toBow), ("mid", xMid), ("stern", -dims.toStern)]
        for (tag, x) in transPts {
            let origin = kin.offset(x: x, y: yC)
            let v = kin.bodyVelocity(x: x, y: yC).v
            let active = abs(v) >= componentDeadbandMps
            let side: TrendSide = active ? (v > 0 ? .starboard : .port) : .steady
            g.items.append(OwnShipItem(kind: .vdot, points: [origin], side: side, strong: false, tag: tag))
            guard active else { continue }
            g.hasBodyVectors = true
            let dir = stbdDir * (v > 0 ? 1.0 : -1.0)
            let len = abs(v) * T
            let tip = origin + dir * len
            g.items.append(OwnShipItem(kind: .vec, points: [origin, tip], side: side, strong: false, tag: tag))
            if let poly = arrowPolygon(tip: tip, dir: dir, shaftLengthMeters: len, mpp: mpp) {
                g.items.append(OwnShipItem(kind: .arrow, points: poly, side: side, strong: false, tag: tag))
            }
            if ticks, tag != "mid" {
                var t = berthTickSeconds
                while t < T - 1e-6 {
                    let p = origin + dir * (abs(v) * t)
                    if let seg = tickSegment(at: p, dir: dir, half: tickHalfPoints * mpp * 0.75) {
                        g.items.append(OwnShipItem(kind: .vtick, points: seg, side: side, strong: false, tag: tag))
                    }
                    t += berthTickSeconds
                }
            }
        }

        // 2) 船中纵向进/退分量
        let uMid = kin.bodyVelocity(x: xMid, y: yC).u
        if abs(uMid) >= componentDeadbandMps {
            g.hasBodyVectors = true
            let origin = kin.offset(x: xMid, y: yC)
            let dir = fwdDir * (uMid > 0 ? 1.0 : -1.0)
            let len = abs(uMid) * T
            let tip = origin + dir * len
            g.items.append(OwnShipItem(kind: .vecLon, points: [origin, tip], side: .steady, strong: false, tag: "midLon"))
            if let poly = arrowPolygon(tip: tip, dir: dir, shaftLengthMeters: len, mpp: mpp) {
                g.items.append(OwnShipItem(kind: .arrow, points: poly, side: .steady, strong: false, tag: "midLon"))
            }
        }
    }

    /// 可选 SEAiq 式首/尾弯曲预测轨迹弧（不画冗余中点弧）。
    private static func appendCurvedBowStern(_ g: inout OwnShipGraphics, now: ShipKinematics, frozen: ShipKinematics, dims: ShipDimensions,
                                             T: Double, mpp: Double, ticks: Bool) {
        let yC = (dims.toStarboard - dims.toPort) / 2
        let pts: [(String, Double)] = [("bow", dims.toBow), ("stern", -dims.toStern)]
        let rAbs = abs(frozen.r)
        let tLimit = rAbs > ShipKinematics.straightEpsilon ? (solidTurnLimitDeg * .pi / 180) / rAbs : Double.infinity
        let tEnd = min(T, tLimit)
        for (tag, x) in pts {
            let origin = now.offset(x: x, y: yC)
            let pv = frozen.bodyVelocity(x: x, y: yC)
            let speed = frozen.velocity(x: x, y: yC).length
            let side: TrendSide = abs(pv.v) < ShipVectors.lateralDeadband ? .steady : (pv.v > 0 ? .starboard : .port)
            g.items.append(OwnShipItem(kind: .vdot, points: [origin], side: side, strong: false, tag: tag))
            guard speed >= ShipVectors.speedDeadband else { continue }
            func pos(_ t: Double) -> Vec2 { origin + frozen.displacement(ofBody: x, y: yC, after: t) }
            let line = sampleTimes(upTo: tEnd).map(pos)
            guard let last = line.last, line.count >= 2 else { continue }
            let totalLen = zip(line, line.dropFirst()).reduce(0.0) { $0 + ($1.1 - $1.0).length }
            guard totalLen >= 0.5 else { continue }
            g.items.append(OwnShipItem(kind: .vec, points: line, side: side, strong: false, tag: tag))
            let dir = line[line.count - 1] - line[line.count - 2]
            if let poly = arrowPolygon(tip: last, dir: dir, shaftLengthMeters: totalLen, mpp: mpp) {
                g.items.append(OwnShipItem(kind: .arrow, points: poly, side: side, strong: false, tag: tag))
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

    private static func appendPredictedOutlines(_ g: inout OwnShipGraphics, sogKnots: Double, cogDeg: Double, headingDeg: Double,
                                                rotDegPerMin: Double?, dims: ShipDimensions, horizon: Double) {
        let clampedH = min(600.0, max(10.0, horizon))
        let step = 10.0
        let count = max(1, min(60, Int((clampedH / step).rounded())))
        let kin = ShipKinematics(sogKnots: sogKnots, cogDeg: cogDeg, headingDeg: headingDeg, rotDegPerMin: rotDegPerMin)

        var candidates: [(ref: Vec2, hdg: Double)] = []
        for i in 1...count {
            let t = Double(i) * step
            candidates.append((kin.displacement(after: t), kin.heading(after: t)))
        }
        guard !candidates.isEmpty else { return }

        let minGap = max(dims.beam, 8.0)
        var keptIndices: [Int] = []
        var lastRef = Vec2(0, 0)
        for (idx, c) in candidates.enumerated() {
            if idx == candidates.count - 1 || (c.ref - lastRef).length >= minGap {
                keptIndices.append(idx)
                lastRef = c.ref
            }
        }

        if keptIndices.count > 4 {
            let n = keptIndices.count
            keptIndices = [keptIndices[0], keptIndices[n / 3], keptIndices[(2 * n) / 3], keptIndices[n - 1]]
        }

        let total = keptIndices.count
        for (i, idx) in keptIndices.enumerated() {
            let c = candidates[idx]
            let frac = total <= 1 ? 0.0 : Double(i) / Double(total - 1)
            let alpha = 0.60 - 0.35 * frac
            let poly = ShipGeometry.pointedHull(ref: c.ref, headingDeg: c.hdg, dims: dims)
            g.items.append(OwnShipItem(kind: .predHull, points: poly + [poly[0]], side: .steady, strong: false, tag: nil, alpha: alpha))
        }
    }
}
