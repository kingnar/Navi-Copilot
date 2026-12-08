import XCTest
@testable import NaviCore

final class PredictionCheckTests: XCTestCase {
    /// 真值：恒 (u, v, r) 船体系运动，按 0.5 s 步长喂给校核器；`assumedROT` = 预测所用 ROT（可与真值不同，模拟 ROT 偏差）。
    private func run(duration: Double, sogKnots: Double, cogDeg: Double, headingDeg: Double, trueROT: Double, assumedROT: Double?,
                     horizon: Double = 30, validAt: (Double) -> Bool = { _ in true }) -> PredictionCheck {
        var pc = PredictionCheck(horizon: horizon)
        let lat0 = 31.0, lon0 = 121.0
        let frame = LocalFrame(lat0: lat0, lon0: lon0)
        let truth = ShipKinematics(sogKnots: sogKnots, cogDeg: cogDeg, headingDeg: headingDeg, rotDegPerMin: trueROT)
        var t = 0.0
        while t <= duration {
            let ll = frame.toLatLon(truth.displacement(after: t))
            let hdg = truth.heading(after: t)
            let rotNow = assumedROT
            // 真实世界中 SOG/COG 随转向变化：COG = COG0 + r·t（恒 (u,v,r) 假设下速度矢量随艏向转）
            let cogNow = cogDeg + trueROT * t / 60
            pc.update(now: t, lat: ll.lat, lon: ll.lon, sogKnots: sogKnots, cogDeg: cogNow, headingDeg: hdg.truncatingRemainder(dividingBy: 360),
                      rotDegPerMin: rotNow, valid: validAt(t))
            t += 0.5
        }
        return pc
    }

    func testPerfectModelGivesNearZeroError() {
        let pc = run(duration: 300, sogKnots: 8, cogDeg: 40, headingDeg: 35, trueROT: 4, assumedROT: 4)
        let s = pc.summary
        XCTAssertNotNil(s)
        XCTAssertLessThan(s!.meanPositionError, 0.05)
        XCTAssertLessThan(s!.meanHeadingError, 0.01)
        XCTAssertGreaterThanOrEqual(s!.count, 3)
    }

    func testRotBiasShowsUpAsHeadingError() {
        // 真值右转 6°/min，预测却用 ROT = 0：30 s 后艏向差 3°
        let pc = run(duration: 200, sogKnots: 0.5, cogDeg: 0, headingDeg: 0, trueROT: 6, assumedROT: 0)
        XCTAssertEqual(pc.summary!.meanHeadingError, 3, accuracy: 0.05)
    }

    func testCollectingUntilThreeSamples() {
        var pc = PredictionCheck(horizon: 30)
        pc.update(now: 0, lat: 31, lon: 121, sogKnots: 5, cogDeg: 0, headingDeg: 0, rotDegPerMin: 0, valid: true)
        XCTAssertNil(pc.summary); XCTAssertTrue(pc.collecting)
    }

    func testNoSamplesWhenStationary() {
        let pc = run(duration: 200, sogKnots: 0.1, cogDeg: 0, headingDeg: 0, trueROT: 0, assumedROT: 0)
        XCTAssertNil(pc.summary, "SOG < 0.3 kn 且 |ROT| < 2°/min：不记预测")
    }

    func testStaleDataPausesAndClearsPending() {
        // 100–140 s 数据过期：期间到期的预测不比对；恢复后重新采集，误差仍≈0 且无异常大值
        let pc = run(duration: 300, sogKnots: 8, cogDeg: 0, headingDeg: 0, trueROT: 0, assumedROT: 0, validAt: { !($0 >= 100 && $0 < 140) })
        XCTAssertNotNil(pc.summary)
        XCTAssertLessThan(pc.summary!.meanPositionError, 0.05)
    }

    func testLateMaturityDiscarded() {
        // 到期后 > 3 s 才有数据 → 作废，不入统计
        var pc = PredictionCheck(horizon: 30)
        pc.update(now: 0, lat: 31, lon: 121, sogKnots: 5, cogDeg: 0, headingDeg: 0, rotDegPerMin: 0, valid: true)
        pc.update(now: 40, lat: 32, lon: 122, sogKnots: 5, cogDeg: 0, headingDeg: 0, rotDegPerMin: 0, valid: true)   // 到期 30 s，已迟 10 s
        XCTAssertNil(pc.summary)
    }

    func testHeadingErrorWrapsAround359To1() {
        // 预测艏向 359°（ROT 0），实际 1°：误差应为 2° 而非 358°。horizon 4 s，每 5 s 记一次，到期时喂入艏向 1° 且 SOG 过低（不再记新预测）。
        var pc = PredictionCheck(horizon: 4)
        for t in [0.0, 5, 10] {
            pc.update(now: t, lat: 31, lon: 121, sogKnots: 0, cogDeg: 0, headingDeg: 359, rotDegPerMin: 3, valid: true)   // |ROT| ≥ 2 → 记预测：359 + 3°/min×4 s = 359.2°
            pc.update(now: t + 4, lat: 31, lon: 121, sogKnots: 0, cogDeg: 0, headingDeg: 1, rotDegPerMin: 0, valid: true)
        }
        XCTAssertEqual(pc.summary!.meanHeadingError, 1.8, accuracy: 0.01)   // 1° 与 359.2° 相差 1.8°
    }
}
