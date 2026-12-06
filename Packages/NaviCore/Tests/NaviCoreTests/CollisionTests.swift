import Testing
import Foundation
@testable import NaviCore

private let nm = Units.metresPerNauticalMile
/// 在 (lat0, lon0) 的正北 / 正东 m 米处生成坐标。
private func offset(_ north: Double, _ east: Double, lat0: Double = 31.2, lon0: Double = 121.5) -> (Double, Double) {
    LocalFrame(lat0: lat0, lon0: lon0).toLatLon(Vec2(east, north))
}
private func ms(_ north: Double, _ east: Double, sog: Double, cog: Double, hdg: Double? = nil, dims: ShipDimensions? = nil) -> MotionState {
    let (la, lo) = offset(north, east); return MotionState(lat: la, lon: lo, sogKnots: sog, cogDeg: cog, headingDeg: hdg, dims: dims)
}
private let own0 = MotionState(lat: 31.2, lon: 121.5, sogKnots: 10, cogDeg: 0)

@Suite struct GeometryTests {
    @Test func frameRoundTripAndScale() {
        let f = LocalFrame(lat0: 31.2, lon0: 121.5)
        let v = f.toENU(lat: 31.2 + 1.0 / 60, lon: 121.5)          // 北 1′ ≈ 1 nm
        #expect(abs(v.n - nm) < 5 && abs(v.e) < 1e-6)
        let back = f.toLatLon(Vec2(1234, -567)); let again = f.toENU(lat: back.lat, lon: back.lon)
        #expect(abs(again.e - 1234) < 1e-6 && abs(again.n + 567) < 1e-6)
    }

    @Test func hullOrientation() {
        // 艏向正北：船首（x=+bow）在北侧，右舷（y=+stbd）在东侧
        let h = ShipGeometry.hull(ref: Vec2(0, 0), headingDeg: 0, dims: .init(toBow: 100, toStern: 20, toPort: 10, toStarboard: 15))
        #expect(abs(h[1].n - 100) < 1e-9 && abs(h[1].e - 15) < 1e-9)    // 首右角
        #expect(abs(h[3].n + 20) < 1e-9 && abs(h[3].e + 10) < 1e-9)     // 尾左角
        let east = ShipGeometry.hull(ref: Vec2(0, 0), headingDeg: 90, dims: .init(toBow: 100, toStern: 20, toPort: 10, toStarboard: 15))
        #expect(abs(east[1].e - 100) < 1e-9 && abs(east[1].n + 15) < 1e-9) // 艏向正东：右舷在南
    }

    @Test func polygonDistanceCases() {
        let a = ShipGeometry.hull(ref: Vec2(0, 0), headingDeg: 0, dims: .init(toBow: 50, toStern: 50, toPort: 10, toStarboard: 10))
        let b = ShipGeometry.hull(ref: Vec2(50, 0), headingDeg: 0, dims: .init(toBow: 50, toStern: 50, toPort: 10, toStarboard: 10))
        #expect(abs(ShipGeometry.distance(a, b) - 30) < 1e-9)               // 并排 50 m 减去两个 10 m 半宽 = 30 m
        let c = ShipGeometry.hull(ref: Vec2(0, 5), headingDeg: 0, dims: .init(toBow: 50, toStern: 50, toPort: 10, toStarboard: 10))
        #expect(ShipGeometry.distance(a, c) == 0)                           // 重叠
        let inner = ShipGeometry.hull(ref: Vec2(0, 0), headingDeg: 0, dims: .init(toBow: 5, toStern: 5, toPort: 2, toStarboard: 2))
        #expect(ShipGeometry.distance(a, inner) == 0)                       // 包含
        let far = ShipGeometry.hull(ref: Vec2(200, 0), headingDeg: 0, dims: .init(toBow: 50, toStern: 50, toPort: 10, toStarboard: 10))
        #expect(abs(ShipGeometry.distance(a, far) - 180) < 1e-9)
    }
}

@Suite struct CPATests {
    @Test func headOnCollisionCourse() {
        let t = ms(0.5 * nm, 0, sog: 10, cog: 180)                          // 正北 0.5 nm，相向 10 kn
        let r = CPA.compute(own: own0, target: t)
        #expect(r.cpaMeters < 5)
        #expect(abs(r.tcpaSeconds! - 0.5 * nm / (20 * Units.mpsPerKnot)) < 1)   // 0.5 nm / 20 kn = 90 s
        #expect(CPA.level(r) == .danger)
    }

    @Test func crossingPassesAhead() {
        let t = ms(0.5 * nm, 0.5 * nm, sog: 5, cog: 270)                    // 东北方，向西航行
        let r = CPA.compute(own: own0, target: t)
        #expect(r.tcpaSeconds != nil && r.cpaMeters > 100)
    }

    @Test func parallelSameSpeedNoTCPA() {
        let t = ms(0.3 * nm, 0.4 * nm, sog: 10, cog: 0)
        let r = CPA.compute(own: own0, target: t)
        #expect(r.tcpaSeconds == nil)
        #expect(abs(r.cpaMeters - r.rangeMeters) < 1e-6)
        #expect(CPA.level(r) == .receding)
    }

    @Test func recedingTargetIsGray() {
        let t = ms(-0.5 * nm, 0, sog: 10, cog: 180)                         // 正后方且向南走远
        let r = CPA.compute(own: own0, target: t)
        #expect(r.tcpaSeconds == nil && CPA.level(r) == .receding)
    }

    @Test func thresholdsDangerCautionSafe() {
        // 目标位于正东 3 nm、向西 10 kn；本船向北 10 kn：计算横距随北偏移变化
        func level(_ northOffset: Double) -> RiskLevel {
            let t = ms(northOffset, 2 * nm, sog: 10, cog: 270)
            return CPA.level(CPA.compute(own: MotionState(lat: 31.2, lon: 121.5, sogKnots: 0.0, cogDeg: 0), target: t))
        }
        // 本船静止：目标 2 nm 外 10 kn 迎面驶来，TCPA = 12 min < 20 min
        #expect(level(0.2 * nm) == .danger)       // CPA 0.2 nm < 0.5
        #expect(level(0.8 * nm) == .caution)      // 0.5–1.0 nm
        #expect(level(1.5 * nm) == .safe)         // > 1 nm，仍在接近
    }

    @Test func nearFieldUsesContourAndDetectsOverlap() {
        let dims = ShipDimensions(toBow: 100, toStern: 100, toPort: 15, toStarboard: 15)
        var own = own0; own.sogKnots = 0; own.headingDeg = 0; own.dims = dims
        let side = ms(0, 60, sog: 0, cog: 0, hdg: 0, dims: dims)           // 并排 60 m，船体间距 30 m
        let r = CPA.compute(own: own, target: side)
        #expect(r.usedContour && abs(r.cpaMeters - 30) < 0.5, "cpa=\(r.cpaMeters)")
        let overlap = ms(0, 20, sog: 0, cog: 0, hdg: 0, dims: dims)
        let r2 = CPA.compute(own: own, target: overlap)
        #expect(r2.cpaMeters == 0 && CPA.level(r2) == .danger)
    }

    @Test func missingSizeFallsBackToDefaultRadius() {
        var own = own0; own.sogKnots = 0
        let t = ms(0, 100, sog: 0, cog: 0)                                  // 都无尺寸：100 − 2×15 = 70
        let r = CPA.compute(own: own, target: t)
        #expect(r.usedContour && abs(r.cpaMeters - 70) < 0.5)
    }
}

@Suite struct TargetStoreTests {
    private func pos(_ mmsi: Int, sog: Int = 0, status: Int = 0, type: Int = 1) -> AISMessage {
        .position(AISPosition(type: type, repeatIndicator: 0, mmsi: mmsi, navStatus: type == 18 ? nil : status, rotRaw: type == 18 ? nil : 0,
                              sogRaw: sog, accuracy: true, lonRaw: Int(121.5 * 600_000), latRaw: Int(31.2 * 600_000),
                              cogRaw: 0, headingRaw: 0, second: 0))
    }

    @Test func mergesStaticAndExcludesOwn() {
        var s = AISTargetStore(ownMMSI: 999)
        s.ingest(pos(1), at: 0)
        s.ingest(.staticVoyage(.init(mmsi: 1, imo: 0, callsign: "X", shipName: "ALPHA", shipType: 70, toBow: 100, toStern: 20,
                                     toPort: 8, toStarboard: 12, draughtDecimetres: 50, destination: "")), at: 1)
        s.ingest(pos(999), at: 1)
        s.ingest(pos(2), fromOwnChannel: true, at: 1)
        #expect(s.targets.count == 1 && s.ignoredOwnReports == 2)
        #expect(s.targets[1]?.name == "ALPHA" && s.targets[1]?.dims?.length == 120)
    }

    @Test func pruneRemovesStale() {
        var s = AISTargetStore(); s.ingest(pos(1), at: 0); s.ingest(pos(2), at: 500)
        s.prune(now: 700)
        #expect(s.targets.keys.sorted() == [2])
    }

    @Test func unavailablePositionNotStored() {
        var s = AISTargetStore()
        s.ingest(.position(AISPosition(type: 1, repeatIndicator: 0, mmsi: 5, navStatus: 0, rotRaw: 0, sogRaw: 0, accuracy: false,
                                       lonRaw: 108_600_000, latRaw: 54_600_000, cogRaw: 0, headingRaw: 0, second: 0)), at: 0)
        #expect(s.targets[5]?.lat == nil && s.targets[5]?.motion == nil)
    }

    @Test func mooringSuppressionRules() {
        var s = AISTargetStore()
        for i in 0..<3 { s.ingest(pos(10, sog: 1), at: Double(i)) }          // SOG 0.1 kn × 3
        let slow = s.targets[10]!
        #expect(RiskAssessor.isMoored(slow, distanceToNearestBerthLine: 30))
        #expect(!RiskAssessor.isMoored(slow, distanceToNearestBerthLine: 80))     // 离泊位线太远
        #expect(!RiskAssessor.isMoored(slow, distanceToNearestBerthLine: nil))
        var moving = slow; moving.slowCount = 2
        #expect(!RiskAssessor.isMoored(moving, distanceToNearestBerthLine: 30))   // 连续次数不足
        var moored = AISTarget(mmsi: 11, lastSeen: 0); moored.navStatus = 5
        #expect(RiskAssessor.isMoored(moored, distanceToNearestBerthLine: nil))   // NavStatus=5 不需要泊位线
        for ty in [31, 32, 50, 52] { var tug = moored; tug.shipType = ty; #expect(!RiskAssessor.isMoored(tug, distanceToNearestBerthLine: 10)) }
    }

    @Test func assessLowersMooredButKeepsThem() {
        var own = own0; own.sogKnots = 0
        let (la, lo) = offset(50, 0)
        var t = AISTarget(mmsi: 20, lastSeen: 0); t.lat = la; t.lon = lo; t.sogKnots = 0; t.cogDeg = 0; t.navStatus = 5
        let normal = RiskAssessor.assess(own: own, targets: [t], berthMode: false)
        let berth = RiskAssessor.assess(own: own, targets: [t], berthMode: true)
        #expect(normal.count == 1 && berth.count == 1)                      // 不隐藏
        #expect(normal[0].level == normal[0].rawLevel && !normal[0].suppressedAsMoored)
        #expect(berth[0].level <= .safe && berth[0].rawLevel == normal[0].rawLevel)
    }
}

@Suite struct PredictionTests {
    @Test func arcMatchesSmallStepIntegration() {
        let sog = 6.0, cog = 40.0, rot = 30.0                                // 30°/min 右转
        let arc = Prediction.arc(sogKnots: sog, cogDeg: cog, rotDegPerMin: rot, horizon: 120, step: 120)
        var e = 0.0, n = 0.0; let dt = 0.01
        for i in 0..<12_000 {
            let c = (cog + rot / 60 * Double(i) * dt) * .pi / 180
            e += sog * Units.mpsPerKnot * sin(c) * dt; n += sog * Units.mpsPerKnot * cos(c) * dt
        }
        #expect(abs(arc[1].e - e) < 0.5 && abs(arc[1].n - n) < 0.5)
    }

    @Test func straightWhenNoRotAndRadiusMatches() {
        let a = Prediction.arc(sogKnots: 10, cogDeg: 90, rotDegPerMin: 0, horizon: 60, step: 60)
        #expect(abs(a[1].e - 10 * Units.mpsPerKnot * 60) < 1e-6 && abs(a[1].n) < 1e-6)
        // 半径 = v / ω：180° 转向后横向偏移 = 直径
        let rot = 60.0, v = 5.0
        let half = Prediction.arc(sogKnots: v, cogDeg: 0, rotDegPerMin: rot, horizon: 180 / (rot / 60), step: 180 / (rot / 60))
        let diameter = 2 * v * Units.mpsPerKnot / (rot * .pi / 10800)
        #expect(abs(half[1].e - diameter) < 1e-6)
    }

    @Test func visibility() {
        #expect(!Prediction.isVisible(sogKnots: 0.1, rotDegPerMin: 1))
        #expect(Prediction.isVisible(sogKnots: 0.1, rotDegPerMin: 3))
        #expect(Prediction.isVisible(sogKnots: 0.2, rotDegPerMin: 0))
    }
}
