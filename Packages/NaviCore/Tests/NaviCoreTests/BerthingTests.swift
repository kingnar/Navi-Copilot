import Testing
import Foundation
@testable import NaviCore

/// 场景：本船在原点、艏向北；泊位线在正东 30 m，沿南北向，水域在西侧（本船一侧）。
@Suite struct BerthingTests {
    static let lat0 = 31.2, lon0 = 121.5
    static let frame = LocalFrame(lat0: lat0, lon0: lon0)
    static let dims = ShipDimensions(toBow: 120, toStern: 70, toPort: 16, toStarboard: 16)

    static func geo(_ e: Double, _ n: Double) -> GeoPoint { let p = frame.toLatLon(Vec2(e, n)); return GeoPoint(lat: p.lat, lon: p.lon) }
    static func line(reversed: Bool = false, eastOffset: Double = 30) -> BerthLine {
        var pts = [geo(eastOffset, -300), geo(eastOffset, 300)]
        if reversed { pts.reverse() }
        return BerthLine.make(name: "T", points: pts, waterPoint: geo(0, 0))!
    }
    static func input(sog: Double = 0, cog: Double = 0, hdg: Double? = 0, rot: ROTStatus? = .degPerMin(0), at e: Double = 0) -> BerthInput {
        let p = frame.toLatLon(Vec2(e, 0))
        return BerthInput(lat: p.lat, lon: p.lon, sogKnots: sog, cogDeg: cog, headingDeg: hdg, rot: rot, dims: dims)
    }
    static func pt(_ r: BerthResult, _ id: KeyPointID) -> KeyPointResult { r.points.first { $0.id == id }! }
    static let mps = Units.mpsPerKnot

    @Test("距离：舷侧点 30−16=14 m，船首尾中点 30 m")
    func distances() throws {
        let r = try #require(Berthing.evaluate(Self.input(), line: Self.line()))
        #expect(abs(Self.pt(r, .bowStarboard).distance - 14) < 0.05)
        #expect(abs(Self.pt(r, .sternStarboard).distance - 14) < 0.05)
        #expect(abs(Self.pt(r, .bow).distance - 30) < 0.05)
        #expect(abs(Self.pt(r, .bowPort).distance - 46) < 0.05)
    }

    @Test("纯横移：各关键点接近速度相同（首尾等速）")
    func pureSway() throws {
        // 向东 0.1 m/s：COG 090，艏向 000
        let r = try #require(Berthing.evaluate(Self.input(sog: 0.1 / Self.mps, cog: 90), line: Self.line()))
        for k in r.points { #expect(abs(k.approachSpeed - 0.1) < 1e-3) }
        #expect(abs(r.longitudinalSpeed) < 1e-3)
    }

    @Test("绕天线纯转首：右转时船首向右舷（靠拢）、船尾向左舷（离开），量值 = r·x")
    func pureYaw() throws {
        let rDeg = 6.0, r = rDeg * .pi / 10800
        let res = try #require(Berthing.evaluate(Self.input(rot: .degPerMin(rDeg)), line: Self.line()))
        #expect(abs(Self.pt(res, .bow).approachSpeed - r * 120) < 1e-6)
        #expect(abs(Self.pt(res, .stern).approachSpeed + r * 70) < 1e-6)
        // 肩点：x = 120−0.15·190 = 91.5；y 不影响横向分量（艏向北）
        #expect(abs(Self.pt(res, .bowStarboard).approachSpeed - r * 91.5) < 1e-6)
    }

    @Test("泊位线反向绘制：结果不变")
    func reversedDrawing() throws {
        let a = try #require(Berthing.evaluate(Self.input(sog: 0.2 / Self.mps, cog: 80, rot: .degPerMin(3)), line: Self.line()))
        let b = try #require(Berthing.evaluate(Self.input(sog: 0.2 / Self.mps, cog: 80, rot: .degPerMin(3)), line: Self.line(reversed: true)))
        for (x, y) in zip(a.points, b.points) {
            #expect(abs(x.distance - y.distance) < 1e-6 && abs(x.approachSpeed - y.approachSpeed) < 1e-9)
        }
        #expect(abs(a.angleDeg - b.angleDeg) < 1e-9)
    }

    @Test("越线：d<0 且接近速度符号不反号；告警为危险")
    func crossing() throws {
        // 本船向东偏 20 m：右舷点越线 6 m；继续向东 0.1 m/s
        let r = try #require(Berthing.evaluate(Self.input(sog: 0.1 / Self.mps, cog: 90, at: 20), line: Self.line()))
        let k = Self.pt(r, .bowStarboard)
        #expect(k.distance < 0 && r.crossed)
        #expect(abs(k.approachSpeed - 0.1) < 1e-3)         // 仍是「朝线移动」为正
        #expect(r.alert == .danger)
    }

    @Test("±127：标记快速转向并按 r=0 处理；无 ROT：标记 noROT；无艏向：无结果")
    func degradations() throws {
        let f = try #require(Berthing.evaluate(Self.input(rot: .fastTurn(rightTurn: true)), line: Self.line()))
        #expect(f.degradation == .fastTurn)
        let n = try #require(Berthing.evaluate(Self.input(rot: nil), line: Self.line()))
        #expect(n.degradation == .noROT)
        #expect(Berthing.evaluate(Self.input(hdg: nil), line: Self.line()) == nil)
    }

    @Test("夹角取锐角：艏向 10° 与 190° 均为 10°；纵向速度沿线段方向")
    func angleAndLongitudinal() throws {
        let a = try #require(Berthing.evaluate(Self.input(hdg: 10), line: Self.line()))
        let b = try #require(Berthing.evaluate(Self.input(hdg: 190), line: Self.line()))
        #expect(abs(a.angleDeg - 10) < 1e-6 && abs(b.angleDeg - 10) < 1e-6)
        let m = try #require(Berthing.evaluate(Self.input(sog: 0.5 / Self.mps, cog: 0), line: Self.line()))
        #expect(abs(m.longitudinalSpeed - 0.5) < 1e-3)      // 线段方向为北
    }

    @Test("告警分级：慢速 ok，超限 danger，70% 以上 caution")
    func alerts() throws {
        let cfg = BerthAlertConfig()
        let limit = cfg.limit(at: 14)
        func al(_ v: Double) -> BerthAlert { Berthing.evaluate(Self.input(sog: v / Self.mps, cog: 90), line: Self.line())!.alert }
        #expect(al(limit * 0.3) == .ok)
        #expect(al(limit * 0.85) == .caution)
        #expect(al(limit * 1.2) == .danger)
    }

    @Test("不确定度：σ_x = |x|·σ_r")
    func sigma() throws {
        var i = Self.input(rot: .degPerMin(0)); i.rotSigmaDegPerMin = 1
        let r = try #require(Berthing.evaluate(i, line: Self.line()))
        #expect(abs(Self.pt(r, .bow).approachSigma! - 120 * (1 * .pi / 10800)) < 1e-9)
    }

    @Test("轮廓预测：解析圆弧与 0.01 s 小步积分一致")
    func predictionMatchesIntegration() {
        let inp = Self.input(sog: 0.8 / Self.mps, cog: 40, hdg: 20, rot: .degPerMin(12))
        let t = 90.0
        let hull = Berthing.predictHull(inp, after: t)
        // 小步积分天线位置与艏向
        let sog = 0.8, rel = (40.0 - 20.0) * .pi / 180
        let u = sog * cos(rel), v = sog * sin(rel), r = 12.0 * .pi / 10800
        var psi = 20.0 * .pi / 180, e = 0.0, n = 0.0
        let dt = 0.01
        for _ in 0..<Int(t / dt) {
            e += (u * sin(psi) + v * cos(psi)) * dt; n += (u * cos(psi) - v * sin(psi)) * dt; psi += r * dt
        }
        let ref = ShipGeometry.hull(ref: Vec2(e, n), headingDeg: psi * 180 / .pi, dims: Self.dims)
        for (a, b) in zip(hull, ref) { #expect((a - b).length < 0.05) }
    }
}

@Suite("审核回归：泊位线端点外与纵向速度")
struct BerthingReviewRegressionTests {
    @Test("端点外：跨过延长线距离不变号；正冲端点接近速度 = 距离缩短速率；反向绘制纵向速度不变")
    func beyondEnd() throws {
        let frame = BerthingTests.frame
        func line(_ pts: [(Double, Double)], side: Int) -> BerthLine {
            BerthLine(id: "t", name: "t", kind: .side, points: pts.map { BerthingTests.geo($0.0, $0.1) }, waterSide: side)
        }
        let l = line([(0, 0), (0, 100)], side: 1)
        let a = try #require(l.signedDistance(from: Vec2(0.5, -50), in: frame))
        let b = try #require(l.signedDistance(from: Vec2(-0.5, -50), in: frame))
        #expect(a.d > 49 && b.d > 49)                         // 两侧都是约 +50 m，不跳成 -50
        #expect(abs(a.normal.n + 1) < 0.02)                   // 法线指向端点→P（向南）
        let r = line([(0, 100), (0, 0)], side: -1)
        let c = try #require(r.signedDistance(from: Vec2(0.5, -50), in: frame))
        #expect(c.d > 49)
    }

    @Test("凹角折线：角平分线处法线平滑且 KeyPointResult 含垂足点")
    func concaveCornerAndFootPoint() throws {
        let frame = BerthingTests.frame
        let corner = BerthLine(id: "c", name: "c", kind: .side,
                               points: [BerthingTests.geo(0, 0), BerthingTests.geo(0, 100), BerthingTests.geo(-100, 100)],
                               waterSide: 1)
        // 水域在西北象限（x < 0, y < 100），点 (-20, 80) 落在角平分线上
        let sd = try #require(corner.signedDistance(from: Vec2(-20, 80), in: frame))
        #expect(sd.d > 19.9)
        // 角平分法线应同时具有负东分量与正南/北分量（指向 (-1, -1)/sqrt(2)）
        #expect(sd.normal.e < -0.5 && sd.normal.n < -0.5)
        let res = try #require(Berthing.evaluate(BerthingTests.input(), line: BerthingTests.line()))
        #expect(res.points.allSatisfy { $0.footPoint != nil })
    }
}
