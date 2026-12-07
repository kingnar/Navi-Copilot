import XCTest
@testable import NaviCore

final class MotionTrendTests: XCTestCase {
    func testSteady() {
        var t = TrendTracker()
        XCTAssertEqual(t.update(sogKnots: 5, cogDeg: 90, headingDeg: 90.5, rotDegPerMin: 0.5).side, .steady)
    }
    func testTurnDirectionAndStrong() {
        var t = TrendTracker()
        let a = t.update(sogKnots: 5, cogDeg: 90, headingDeg: 90, rotDegPerMin: 3)
        XCTAssertEqual(a.side, .starboard); XCTAssertTrue(a.fromTurn); XCTAssertFalse(a.strong)
        var t2 = TrendTracker()
        let b = t2.update(sogKnots: 5, cogDeg: 90, headingDeg: 90, rotDegPerMin: -9)
        XCTAssertEqual(b.side, .port); XCTAssertTrue(b.strong)
    }
    func testTurnHysteresis() {
        var t = TrendTracker()
        _ = t.update(sogKnots: 0, cogDeg: 0, headingDeg: 0, rotDegPerMin: 2.2)
        XCTAssertEqual(t.update(sogKnots: 0, cogDeg: 0, headingDeg: 0, rotDegPerMin: 1.7).side, .starboard)   // 未跌破 1.5
        XCTAssertEqual(t.update(sogKnots: 0, cogDeg: 0, headingDeg: 0, rotDegPerMin: 1.2).side, .steady)
        XCTAssertEqual(t.update(sogKnots: 0, cogDeg: 0, headingDeg: 0, rotDegPerMin: 1.8).side, .steady)      // 未达 2
    }
    func testRotUnknownNoTurnButDriftStillWorks() {
        var t = TrendTracker()
        let m = t.update(sogKnots: 5, cogDeg: 100, headingDeg: 90, rotDegPerMin: nil)
        XCTAssertFalse(m.rotKnown); XCTAssertEqual(m.side, .starboard); XCTAssertFalse(m.fromTurn)
    }
    func testDriftWrapAround() {
        var t = TrendTracker()
        XCTAssertEqual(t.update(sogKnots: 5, cogDeg: 355, headingDeg: 5, rotDegPerMin: 0).side, .port)    // β = −10°
        var t2 = TrendTracker()
        XCTAssertEqual(t2.update(sogKnots: 5, cogDeg: 5, headingDeg: 355, rotDegPerMin: 0).side, .starboard)
    }
    func testDriftIgnoredAtLowSpeedOrNoHeading() {
        var t = TrendTracker()
        XCTAssertEqual(t.update(sogKnots: 0.3, cogDeg: 120, headingDeg: 90, rotDegPerMin: 0).side, .steady)
        XCTAssertEqual(t.update(sogKnots: 5, cogDeg: 120, headingDeg: nil, rotDegPerMin: 0).side, .steady)
    }
    func testTurnOverridesDrift() {
        var t = TrendTracker()
        XCTAssertEqual(t.update(sogKnots: 5, cogDeg: 80, headingDeg: 90, rotDegPerMin: 4).side, .starboard)
    }
}
