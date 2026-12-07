import XCTest
@testable import NaviCore

final class ShipVectorsTests: XCTestCase {
    // 天线距首 150 / 尾 50 / 左右 16，长 200
    let dims = ShipDimensions(toBow: 150, toStern: 50, toPort: 16, toStarboard: 16)

    func vec(_ v: [ShipVector], _ p: VectorPoint) -> ShipVector { v.first { $0.point == p }! }

    func testPureSwayAllEqual() {
        // 艏向 0，COG 90（纯右舷横移 0.1 m/s ≈ 0.194 kn），无转动
        let kn = 0.1 / Units.mpsPerKnot
        let v = ShipVectors.compute(sogKnots: kn, cogDeg: 90, headingDeg: 0, rotDegPerMin: 0, dims: dims)
        for x in v { XCTAssertEqual(x.velocity.e, 0.1, accuracy: 1e-9); XCTAssertEqual(x.velocity.n, 0, accuracy: 1e-9); XCTAssertEqual(x.side, .starboard) }
    }
    func testRotationAboutAntennaBowRightSternLeft() {
        // 绕天线纯右转 6°/min：首点向右舷，尾点向左舷
        let v = ShipVectors.compute(sogKnots: 0, cogDeg: 0, headingDeg: 0, rotDegPerMin: 6, dims: dims)
        let r = 6 * Double.pi / 10800
        XCTAssertEqual(vec(v, .bow).lateral, r * 150, accuracy: 1e-9)
        XCTAssertEqual(vec(v, .stern).lateral, -r * 50, accuracy: 1e-9)
        XCTAssertEqual(vec(v, .mid).lateral, r * 50, accuracy: 1e-9)       // x = (150−50)/2
        XCTAssertEqual(vec(v, .bow).side, .starboard); XCTAssertEqual(vec(v, .stern).side, .port)
    }
    func testLateralDeadband() {
        let v = ShipVectors.compute(sogKnots: 0, cogDeg: 0, headingDeg: 0, rotDegPerMin: 1, dims: dims)   // r·150 ≈ 0.044 → 右舷；r·(−50) ≈ −0.015 → 死区
        XCTAssertEqual(vec(v, .bow).side, .starboard); XCTAssertEqual(vec(v, .stern).side, .steady)
    }
    func testHeadingEastRotatesENU() {
        // 艏向 90：首点向右舷 = 向南（n < 0）
        let v = ShipVectors.compute(sogKnots: 0, cogDeg: 0, headingDeg: 90, rotDegPerMin: 6, dims: dims)
        XCTAssertLessThan(vec(v, .bow).velocity.n, 0)
        XCTAssertEqual(vec(v, .bow).origin.e, 150, accuracy: 1e-9)
    }
    func testLengthProportionalAndCap() {
        let a = ShipVectors.length(speed: 0.1, shipLength: 200, scale: .standard)!
        let b = ShipVectors.length(speed: 0.2, shipLength: 200, scale: .standard)!
        XCTAssertEqual(a, 40, accuracy: 1e-9); XCTAssertEqual(b, 2 * a, accuracy: 1e-9)
        XCTAssertEqual(ShipVectors.length(speed: 0.1, shipLength: 100, scale: .standard)!, 20, accuracy: 1e-9)   // 与船长成正比
        XCTAssertEqual(ShipVectors.length(speed: 5, shipLength: 200, scale: .standard)!, 400, accuracy: 1e-9)    // 封顶 2L
        XCTAssertNil(ShipVectors.length(speed: 0.01, shipLength: 200, scale: .standard))
    }
    func testScaleLevels() {
        XCTAssertEqual(ShipVectors.length(speed: 0.1, shipLength: 200, scale: .large)!, 200 * 0.1 / 0.3, accuracy: 1e-9)
        XCTAssertEqual(ShipVectors.length(speed: 0.1, shipLength: 200, scale: .xlarge)!, 100, accuracy: 1e-9)
    }
}
