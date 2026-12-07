import Testing
@testable import NaviCore

@Suite struct LatencyTests {
    @Test func stampAgeBasics() {
        // 墙钟 12:00:10.0，报文秒戳 8 → 时龄约 1.5 s（取整中值修正 0.5）
        #expect(abs(OwnShipFusion.stampAge(second: 8, utcNow: 600 + 10.0, limit: 30) - 1.5) < 1e-9)
        // 跨分钟回绕：墙钟 :02，秒戳 58 → 约 3.5 s
        #expect(abs(OwnShipFusion.stampAge(second: 58, utcNow: 602.0, limit: 30) - 3.5) < 1e-9)
        // 秒戳不可用 / 无墙钟 / 超限 → 不修正
        #expect(OwnShipFusion.stampAge(second: 60, utcNow: 610, limit: 30) == 0)
        #expect(OwnShipFusion.stampAge(second: 5, utcNow: nil, limit: 30) == 0)
        #expect(OwnShipFusion.stampAge(second: 10, utcNow: 50, limit: 30) == 0)      // 40 s > 30
    }

    @Test func sourceDelayShiftsObservationTime() {
        var cfg = FusionConfig(); cfg.sourceDelay["plug"] = 2.0
        var f = OwnShipFusion(config: cfg)
        let rmc = NMEAData.rmc(NMEAData.RMC(utc: nil, date: nil, statusA: true, latitude: 31, longitude: 121, sogKnots: 1, cogTrue: 90, magneticVariation: nil, mode: "A"))
        f.ingest(rmc, source: "plug", at: 100)
        let snap = f.snapshot(at: 100)
        #expect(abs((snap.position?.ageSeconds ?? 0) - 2.0) < 1e-9)       // 观测早于到达 2 s
    }

    @Test func outOfOrderOldDataIgnored() {
        var f = OwnShipFusion()
        f.ingest(.rmc(NMEAData.RMC(utc: nil, date: nil, statusA: true, latitude: 31.2, longitude: 121, sogKnots: 1, cogTrue: 90, magneticVariation: nil, mode: "A")), source: "p", at: 100)
        var cfg = FusionConfig(); cfg.sourceDelay["slow"] = 5
        f.config = cfg
        f.ingest(.rmc(NMEAData.RMC(utc: nil, date: nil, statusA: true, latitude: 30.0, longitude: 121, sogKnots: 1, cogTrue: 90, magneticVariation: nil, mode: "A")), source: "slow", at: 101)   // 观测 96 s 前 < 100
        #expect(f.snapshot(at: 101).position?.value.latitude == 31.2)
    }
}
