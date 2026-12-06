import Testing
@testable import NaviCore

@Suite struct HeadingKalmanTests {
    /// 真实艏向以 rate°/min 匀速变化，按 interval 秒给出 1° 量化观测。
    private func run(rateDegPerMin: Double, interval: Double, duration: Double, start: Double = 100,
                     terminalRot: (sigma: Double, bias: Double)? = nil) -> HeadingKalman {
        var k = HeadingKalman()
        var t = 0.0
        while t <= duration {
            let truth = start + rateDegPerMin / 60 * t
            k.updateHeading(HeadingKalman.wrap(truth.rounded()), at: t)
            if let r = terminalRot { k.updateRate(degPerMin: rateDegPerMin + r.bias, sigmaDegPerMin: r.sigma, at: t) }
            t += interval
        }
        return k
    }

    @Test func steadyHeadingGivesNearZeroRate() {
        let k = run(rateDegPerMin: 0, interval: 10, duration: 300)
        #expect(abs(k.rateDegPerMin) < 1.0)
    }

    @Test func tracksConstantTurnWithQuantizedAISHeading() {
        // 12°/min 右转，VDO 约 10 s 一报、1° 量化。
        let k = run(rateDegPerMin: 12, interval: 10, duration: 300)
        #expect(abs(k.rateDegPerMin - 12) < 3.0, "rate=\(k.rateDegPerMin)")
    }

    @Test func handlesWrapAcrossNorth() {
        let k = run(rateDegPerMin: 20, interval: 5, duration: 300, start: 340) // 跨 0°
        #expect(abs(k.rateDegPerMin - 20) < 3.0, "rate=\(k.rateDegPerMin)")
        #expect(k.heading >= 0 && k.heading < 360)
    }

    @Test func terminalRotReducesRateUncertainty() {
        let vdoOnly = run(rateDegPerMin: 5, interval: 10, duration: 200)
        let withRot = run(rateDegPerMin: 5, interval: 10, duration: 200, terminalRot: (0.5, 0))
        #expect(withRot.rateSigmaDegPerMin < vdoOnly.rateSigmaDegPerMin)
        #expect(abs(withRot.rateDegPerMin - 5) < 1.0)
    }

    @Test func biasedRotIsVisibleAsOffset() {
        // 终端 ROT 有 +1°/min 零偏且权重很高时，估计被拉偏——这正是零偏校核存在的原因。
        let k = run(rateDegPerMin: 0, interval: 10, duration: 200, terminalRot: (0.2, 1.0))
        #expect(k.rateDegPerMin > 0.5)
    }

    @Test func outOfOrderAndNonFiniteAreIgnored() {
        var k = HeadingKalman()
        k.updateHeading(90, at: 10)
        k.updateHeading(120, at: 5)            // 乱序
        k.updateHeading(.nan, at: 11)
        #expect(abs(k.heading - 90) < 1e-9)
    }

    @Test func extrapolationFollowsRate() {
        let k = run(rateDegPerMin: 60, interval: 1, duration: 120)
        let h0 = k.headingExtrapolated(to: k.lastTime!)
        let h1 = k.headingExtrapolated(to: k.lastTime! + 2)
        #expect(abs(HeadingKalman.wrapSigned(h1 - h0) - 2) < 0.6)
    }
}
