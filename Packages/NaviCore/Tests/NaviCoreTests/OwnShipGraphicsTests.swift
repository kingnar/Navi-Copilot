import XCTest
@testable import NaviCore

final class OwnShipGraphicsTests: XCTestCase {
    // 天线距首 150 / 尾 50 / 左右 16，长 200 → 船中在天线前 50 m
    let dims = ShipDimensions(toBow: 150, toStern: 50, toPort: 16, toStarboard: 16)

    private func steady(rotKnown: Bool = true) -> MotionTrend { MotionTrend(side: .steady, strong: false, fromTurn: false, rotKnown: rotKnown) }
    private func turn(_ s: TrendSide, strong: Bool = false) -> MotionTrend { MotionTrend(side: s, strong: strong, fromTurn: true, rotKnown: true) }

    private func make(sog: Double = 6, cog: Double = 0, hdg: Double? = 0, rot: Double? = nil, age: Double? = 1, fast: Bool = false,
                      dims: ShipDimensions? = nil, mode: OwnShipMode = .navigation, trend: MotionTrend? = nil,
                      prefs: OwnShipDisplayPrefs = OwnShipDisplayPrefs(), frozen: ShipKinematics? = nil) -> OwnShipGraphics {
        let d = dims ?? self.dims
        return OwnShipGraphics.make(OwnShipGraphicsInput(
            sogKnots: sog, cogDeg: cog, headingDeg: hdg, rotDegPerMin: rot, rotAgeSeconds: age, rotFastTurn: fast, dims: d, mode: mode,
            trend: trend ?? steady(), prefs: prefs, metersPerPoint: 1, frozenVectorKinematics: frozen))
    }
    private func items(_ g: OwnShipGraphics, _ k: OwnShipItem.Kind, tag: String? = nil) -> [OwnShipItem] {
        g.items.filter { $0.kind == k && (tag == nil || $0.tag == tag) }
    }
    private func len(_ pts: [Vec2]) -> Double { zip(pts, pts.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length } }

    func testConningAtMidshipsWhenDimsAndHeadingKnown() {
        let g = make(hdg: 90)
        XCTAssertEqual(g.conningSource, .midships)
        // 艏向 90°（朝东）：船中在天线东侧 50 m
        XCTAssertEqual(g.conning.e, 50, accuracy: 1e-9); XCTAssertEqual(g.conning.n, 0, accuracy: 1e-9)
    }

    func testConningFallsBackToAntennaWithoutHeading() {
        let g = make(hdg: nil)
        XCTAssertEqual(g.conningSource, .antenna)
        XCTAssertEqual(g.conning, Vec2(0, 0))
        XCTAssertTrue(items(g, .hull).isEmpty, "艏向未知 / 过期：不画船体")
        XCTAssertTrue(items(g, .heading).isEmpty, "艏向未知 / 过期：不画艏向线")
        XCTAssertFalse(items(g, .cog).isEmpty, "航迹矢量仍可由 COG 画出")
    }

    func testHeadingLineFixedLengthIndependentOfSpeed() {
        for sog in [0.5, 6, 20] {
            let g = make(sog: sog)
            let h = items(g, .heading)
            XCTAssertEqual(h.count, 1)
            XCTAssertEqual(len(h[0].points), 2 * 1852, accuracy: 1e-6)
        }
    }

    func testTrackLengthProportionalToSpeedAndTime() {
        func trackLen(_ sog: Double, _ minutes: Double) -> Double {
            var p = OwnShipDisplayPrefs(); p.vectorMinutes = minutes
            let g = make(sog: sog, prefs: p)
            return len(items(g, .cog).first { $0.points.count > 2 }!.points)
        }
        let base = trackLen(6, 6)
        XCTAssertEqual(base, 6 * Units.mpsPerKnot * 360, accuracy: 1e-6)
        XCTAssertEqual(trackLen(12, 6), 2 * base, accuracy: 1e-6)        // 速度翻倍 → 长度翻倍
        XCTAssertEqual(trackLen(6, 12), 2 * base, accuracy: 1e-6)        // 时间翻倍 → 长度翻倍
    }

    func testStraightWhenRotBelowThresholdStaleFastOrUserStraight() {
        let calm = make(rot: 1, trend: steady())
        XCTAssertFalse(calm.curved); XCTAssertEqual(calm.straightReason, .belowThreshold)

        let stale = make(rot: 6, age: 16, trend: turn(.starboard))
        XCTAssertFalse(stale.curved); XCTAssertEqual(stale.straightReason, .rotStale)

        let fast = make(rot: nil, fast: true, trend: steady(rotKnown: false))
        XCTAssertFalse(fast.curved); XCTAssertEqual(fast.straightReason, .fastTurn)

        var p = OwnShipDisplayPrefs(); p.straightVector = true
        let user = make(rot: 6, trend: turn(.starboard), prefs: p)
        XCTAssertFalse(user.curved); XCTAssertEqual(user.straightReason, .userPreference)

        let ok = make(rot: 6, age: 14.9, trend: turn(.starboard))
        XCTAssertTrue(ok.curved); XCTAssertNil(ok.straightReason)
    }

    func testStraightTrackIsStraightLine() {
        let g = make(sog: 6, cog: 45, rot: nil)
        let pts = items(g, .cog).first { $0.points.count > 2 }!.points
        let d = pts.last! - pts.first!
        for q in pts { // 所有点共线
            let v = q - pts.first!
            XCTAssertEqual(v.e * d.n - v.n * d.e, 0, accuracy: 1e-6)
        }
        XCTAssertEqual(atan2(d.e, d.n) * 180 / .pi, 45, accuracy: 1e-9)
    }

    func testCurvedTrackBendsToStarboardAndIsTruncatedAt90Degrees() {
        // 右转 30°/min：90° 用时 180 s；矢量时间 6 min → 实线只到 180 s，其后淡点
        let g = make(sog: 6, cog: 0, rot: 30, dims: ShipDimensions(toBow: 100, toStern: 100, toPort: 16, toStarboard: 16), trend: turn(.starboard))   // 天线在船中 → 参考点 = 天线
        XCTAssertTrue(g.curved)
        let solid = items(g, .cog).first { $0.points.count > 2 }!.points
        let end = solid.last! - solid.first!
        // 半径 = v/r，转过 90° 后终点在 (R, R)（艏向北、右转）
        let v = 6 * Units.mpsPerKnot, r = 30 * Double.pi / 10800
        XCTAssertEqual(end.e, v / r, accuracy: 0.5); XCTAssertEqual(end.n, v / r, accuracy: 0.5)
        XCTAssertFalse(items(g, .trend).isEmpty, "转向时画淡点趋势")
    }

    func testTrendDotsOnlyWhenCurvedAndNotLongerThan135Degrees() {
        // 30°/min：135° 用时 270 s；T=6 min：max(T, 0.5T+solid)=360 → 受 270 s 限制
        let g = make(sog: 6, rot: 30, trend: turn(.starboard))
        let solid = items(g, .cog).first { $0.points.count > 2 }!.points
        let dots = items(g, .trend).first!.points
        XCTAssertEqual(dots.first!.e, solid.last!.e, accuracy: 1e-6)
        XCTAssertGreaterThan(len(dots), 0)
        // 直线时无淡点
        XCTAssertTrue(items(make(sog: 6), .trend).isEmpty)
    }

    func testTicksSpacingNavigationOneMinuteWithMajorEverySix() {
        var p = OwnShipDisplayPrefs(); p.vectorMinutes = 12
        let g = make(sog: 6, prefs: p)
        let minor = items(g, .tick).count, major = items(g, .tickMajor).count
        XCTAssertEqual(minor + major, 11)          // 60,120,…,660 s 共 11 个
        XCTAssertEqual(major, 1)                   // 360 s
    }

    func testTicksBerthingEveryThirtySeconds() {
        let g = make(sog: 0.2, mode: .berthing)    // T = 6 min = 360 s → 30…330 s 共 11 个
        XCTAssertEqual(items(g, .tick).count + items(g, .tickMajor).count, 11)
    }

    func testNavigationHidesTrackBelowSpeedThresholdBerthingShowsCreep() {
        XCTAssertTrue(items(make(sog: 0.1, mode: .navigation), .cog).isEmpty)       // < 0.15 kn
        XCTAssertFalse(items(make(sog: 0.1, mode: .berthing), .cog).isEmpty)        // 0.05 m/s ≥ 0.02 m/s
        XCTAssertTrue(items(make(sog: 0.02, mode: .berthing), .cog).isEmpty)        // 0.010 m/s < 0.02 m/s
    }

    func testSideHeadingLinesAndBeamLine() {
        var p = OwnShipDisplayPrefs(); p.sideHeadingDeg = 5
        let g = make(hdg: 0, prefs: p)
        let sides = items(g, .side)
        XCTAssertEqual(sides.count, 2)
        let bearings = sides.map { atan2($0.points[1].e - $0.points[0].e, $0.points[1].n - $0.points[0].n) * 180 / .pi }.sorted()
        XCTAssertEqual(bearings[0], -5, accuracy: 1e-9); XCTAssertEqual(bearings[1], 5, accuracy: 1e-9)
        XCTAssertTrue(items(make(), .beam).isEmpty)                                  // 航行默认无横线
        XCTAssertEqual(items(make(sog: 0.2, mode: .berthing), .beam).count, 1)       // 助泊默认有
    }

    func testBodyVectorsSidesForStarboardTurn() {
        // 默认正交分量模式：绕天线右转 6°/min、几乎不动：首点向右舷（绿）、尾点向左舷（红）
        let g = make(sog: 0.05, rot: 6, mode: .berthing, trend: turn(.starboard))
        XCTAssertTrue(g.hasBodyVectors)
        XCTAssertEqual(items(g, .vdot, tag: "bow").first?.side, .starboard)
        XCTAssertEqual(items(g, .vdot, tag: "stern").first?.side, .port)
        let bow = items(g, .vec, tag: "bow").first!.points
        XCTAssertGreaterThan(bow.last!.e - bow.first!.e, 1)
        // 可选弯曲弧模式下同样首右尾左
        var p = OwnShipDisplayPrefs(); p.bodyVectorStyle = .curvedPaths
        let gc = make(sog: 0.05, rot: 6, mode: .berthing, trend: turn(.starboard), prefs: p)
        let bowC = items(gc, .vec, tag: "bow").first { $0.points.count > 2 }!.points
        XCTAssertGreaterThan(bowC.last!.e - bowC.first!.e, 1)
    }

    func testOrthogonalBodyVectorsActiveAtZeroRotParallelBerthing() {
        // ROT = 0 纯平行右横移 0.1 m/s（> 0.03 kn）：船首、船中、船尾均有横向矢量且均为右舷绿
        let kn = 0.1 / Units.mpsPerKnot
        let g = make(sog: kn, cog: 90, hdg: 0, rot: nil, mode: .berthing, trend: steady())
        XCTAssertTrue(g.hasBodyVectors)
        for tag in ["bow", "mid", "stern"] {
            let v = items(g, .vec, tag: tag).first
            XCTAssertNotNil(v, "缺 \(tag) 横向矢量")
            XCTAssertEqual(v?.side, .starboard)
            XCTAssertEqual(len(v!.points), 0.1 * 360, accuracy: 0.2)
            XCTAssertFalse(items(g, .arrow, tag: tag).isEmpty)
        }
        // 非靠泊模式下不画首中尾矢量
        XCTAssertFalse(make(sog: kn, cog: 90, hdg: 0, rot: nil, mode: .navigation, trend: steady()).hasBodyVectors)
    }

    func testMidshipsLongitudinalVectorWhenMovingAheadAtCreepSpeed() {
        let g = make(sog: 0.2, cog: 0, hdg: 0, rot: 0, mode: .berthing, trend: steady())
        let lon = items(g, .vecLon, tag: "midLon")
        XCTAssertEqual(lon.count, 1)
        XCTAssertEqual(len(lon[0].points), 0.2 * Units.mpsPerKnot * 360, accuracy: 0.1)
        XCTAssertFalse(items(g, .arrow, tag: "midLon").isEmpty)
    }

    func testCurvedModeAbsentWithoutRotOrWhenStaleOrNotBerthing() {
        var p = OwnShipDisplayPrefs(); p.bodyVectorStyle = .curvedPaths
        XCTAssertFalse(make(sog: 0.2, rot: nil, mode: .berthing, trend: steady(rotKnown: false), prefs: p).hasBodyVectors)
        XCTAssertFalse(make(sog: 0.2, rot: 6, age: 20, mode: .berthing, trend: turn(.starboard), prefs: p).hasBodyVectors)
        XCTAssertFalse(make(sog: 0.2, rot: 6, mode: .navigation, trend: turn(.starboard), prefs: p).hasBodyVectors)
        XCTAssertFalse(make(sog: 0.2, rot: 6, mode: .berthing, trend: steady(), prefs: p).hasBodyVectors)
    }

    func testBodyVectorLengthMatchesKinematics() {
        // 天线在船中、纯横移 0.1 m/s、右转 2.5°/min：首横向 > 中横向 > 尾横向
        let kn = 0.1 / Units.mpsPerKnot
        let sym = ShipDimensions(toBow: 100, toStern: 100, toPort: 16, toStarboard: 16)
        let g = make(sog: kn, cog: 90, hdg: 0, rot: 2.5, dims: sym, mode: .berthing, trend: turn(.starboard))
        func L(_ tag: String) -> Double { len(items(g, .vec, tag: tag).first!.points) }
        XCTAssertEqual(L("mid"), 36, accuracy: 0.5)
        XCTAssertGreaterThan(L("bow"), L("mid")); XCTAssertGreaterThan(L("mid"), L("stern"))
    }

    func testFrozenKinematicsKeepsShapeWhileOriginFollowsCurrentFrame() {
        var p = OwnShipDisplayPrefs(); p.bodyVectorStyle = .curvedPaths
        let frozen = ShipKinematics(sogKnots: 0.2, cogDeg: 0, headingDeg: 0, rotDegPerMin: 4)
        let a = make(sog: 0.2, cog: 0, hdg: 0, rot: 4, mode: .berthing, trend: turn(.starboard), prefs: p, frozen: frozen)
        let b = make(sog: 0.2, cog: 0, hdg: 3, rot: 4, mode: .berthing, trend: turn(.starboard), prefs: p, frozen: frozen)   // 艏向抖动 3°
        let pa = items(a, .vec, tag: "bow").first { $0.points.count > 2 }!.points
        let pb = items(b, .vec, tag: "bow").first { $0.points.count > 2 }!.points
        let sa = pa.map { $0 - pa[0] }, sb = pb.map { $0 - pb[0] }
        XCTAssertEqual(sa.count, sb.count)
        for (x, y) in zip(sa, sb) { XCTAssertLessThan((x - y).length, 1e-9, "冻结运动学下弧线形状不随艏向抖动变化") }
        XCTAssertNotEqual(pa[0], pb[0], "起点跟随当前艏向")
    }

    func testPointedHullHasFiveVerticesAndPredictedOutlinesCappedAtFour() {
        let g = make(sog: 2.0, cog: 0, hdg: 0, rot: 6, mode: .berthing, trend: turn(.starboard))
        let hull = items(g, .hull).first!
        XCTAssertEqual(hull.points.count, 5)
        let preds = items(g, .predHull)
        XCTAssertGreaterThanOrEqual(preds.count, 1)
        XCTAssertLessThanOrEqual(preds.count, 4)
        XCTAssertEqual(preds.first?.points.count, 6) // 闭合 5 顶点折线
    }

    func testPivotAppearsWithinRangeAndEqualsMinusVOverR() {
        // 绕前方 20 m 处转动（相对天线）：v = −r·20
        let r = 4 * Double.pi / 10800
        let kn = 0.1 / Units.mpsPerKnot
        // 构造 SOG/COG 使天线横向速度 = −r·20 ≈ −0.0233 m/s、纵向 0.1 m/s：COG 在艏向左侧
        let u = 0.1, v = -r * 20
        let sog = (u * u + v * v).squareRoot() / Units.mpsPerKnot
        let cog = atan2(v, u) * 180 / .pi
        _ = kn
        let g = make(sog: sog, cog: cog, hdg: 0, rot: 4, mode: .berthing, trend: turn(.starboard))
        XCTAssertNotNil(g.pivot)
        XCTAssertEqual(g.pivot!.bodyX, 20, accuracy: 1e-6)
        XCTAssertEqual(g.pivot!.aftOfBow!, 150 - 20, accuracy: 1e-6)
        XCTAssertEqual(items(g, .pivotCross).count, 2)
    }

    func testPivotHiddenWhenFarOutsideShip() {
        // 近乎纯平移（转动极小但被判趋势）→ x 很大，超出 2×max(L, 60) → 不画
        let g = make(sog: 0.6, cog: 90, hdg: 0, rot: 2.1, mode: .berthing, trend: turn(.starboard))
        XCTAssertNil(g.pivot)
    }

    func testUsableROTGate() {
        XCTAssertEqual(OwnShipGraphics.usableROT(5, ageSeconds: 15), 5)
        XCTAssertNil(OwnShipGraphics.usableROT(5, ageSeconds: 15.1))
        XCTAssertNil(OwnShipGraphics.usableROT(5, ageSeconds: nil))
        XCTAssertNil(OwnShipGraphics.usableROT(nil, ageSeconds: 1))
    }
}
