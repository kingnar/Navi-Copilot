import Testing
@testable import NaviCore

private func ais(lat: Double = 31.2, lon: Double = 121.5, sog: Int = 20, cog: Int = 900, hdg: Int = 90,
                 rot: Int = 0) -> AISPosition {
    AISPosition(type: 1, repeatIndicator: 0, mmsi: 1, navStatus: 0, rotRaw: rot, sogRaw: sog, accuracy: true,
                lonRaw: Int((lon * 600_000).rounded()), latRaw: Int((lat * 600_000).rounded()),
                cogRaw: cog, headingRaw: hdg, second: 10)
}
private func rmc(_ lat: Double, _ lon: Double, valid: Bool = true) -> NMEAData {
    .rmc(.init(utc: "000000", date: "061226", statusA: valid, latitude: lat, longitude: lon,
               sogKnots: 0.4, cogTrue: 10, magneticVariation: nil, mode: valid ? "A" : "N"))
}

@Suite struct FreshnessTests {
    @Test func thresholdsPerSourceType() {
        #expect(Freshness.threshold(isVDO: false, medianInterval: 1) == 3)
        #expect(Freshness.threshold(isVDO: false, medianInterval: 0.1) == 1)   // 下限
        #expect(Freshness.threshold(isVDO: false, medianInterval: 5) == 5)     // 上限
        #expect(Freshness.threshold(isVDO: true, medianInterval: 10) == 30)
        #expect(Freshness.threshold(isVDO: true, medianInterval: 2) == 10)     // 下限
        #expect(Freshness.threshold(isVDO: true, medianInterval: 60) == 35)    // 上限
        #expect(Freshness.threshold(isVDO: true, medianInterval: nil) == 30)
    }
}

@Suite struct OwnShipFusionTests {
    @Test func gnssPreferredOverVDOForPosition() {
        var f = OwnShipFusion()
        f.ingest(ownAIS: ais(lat: 31.0), source: "vdo", at: 0)
        f.ingest(rmc(31.2, 121.5), source: "plug", at: 0.5)
        let s = f.snapshot(at: 1)
        #expect(s.position?.origin == .gnss && s.position?.fresh == true)
        #expect(s.heading?.origin == .ownAIS)
    }

    @Test func fallsBackToVDOWhenGNSSStale() {
        var f = OwnShipFusion()
        f.ingest(rmc(31.2, 121.5), source: "plug", at: 0)
        f.ingest(ownAIS: ais(lat: 31.0), source: "vdo", at: 8)
        let s = f.snapshot(at: 10)               // GNSS 已 10 s 未更新（门槛 3 s），VDO 仍新鲜
        #expect(s.position?.origin == .ownAIS && s.position?.fresh == true)
    }

    @Test func staleValueIsFlaggedNotFilled() {
        var f = OwnShipFusion()
        f.ingest(ownAIS: ais(), source: "vdo", at: 0)
        let s = f.snapshot(at: 100)
        #expect(s.position?.fresh == false && s.heading?.fresh == false)
        #expect(OwnShipFusion().snapshot(at: 5).position == nil)
    }

    @Test func invalidGNSSIsRejectedAndCounted() {
        var f = OwnShipFusion()
        f.ingest(rmc(31.2, 121.5, valid: false), source: "plug", at: 0)
        f.ingest(.gga(.init(utc: nil, latitude: nil, longitude: nil, quality: 0, satellites: nil, hdop: nil, altitude: nil)),
                 source: "plug", at: 0)
        #expect(f.rejectedInvalid == 2)
        #expect(f.snapshot(at: 1).position == nil)
    }

    @Test func aisUnavailableValuesNotUsed() {
        var f = OwnShipFusion()
        f.ingest(ownAIS: ais(sog: 1023, cog: 3600, hdg: 511, rot: -128), source: "vdo", at: 0)
        let s = f.snapshot(at: 1)
        #expect(s.velocity == nil && s.heading == nil && s.rot == nil)
        #expect(s.position != nil)
    }

    @Test func nmeaHeadingIgnoredByDefaultUsedWhenEnabled() {
        var f = OwnShipFusion()
        f.ingest(.hdt(.init(headingTrue: 45)), source: "plug", at: 0)
        #expect(f.snapshot(at: 0.5).heading == nil)
        var cfg = FusionConfig(); cfg.useNMEAHeading = true
        var g = OwnShipFusion(config: cfg)
        g.ingest(.hdt(.init(headingTrue: 45)), source: "gyro", at: 0)
        #expect(g.snapshot(at: 0.5).heading?.origin == .nmeaHeading)
    }

    @Test func rot127IsFastTurnNotNumeric() {
        var f = OwnShipFusion()
        f.ingest(ownAIS: ais(rot: 127), source: "vdo", at: 0)
        let s = f.snapshot(at: 1)
        #expect(s.rot?.value == .fastTurn(rightTurn: true))
    }

    @Test func rotEstimatedFromVDOHeadingSequence() {
        var f = OwnShipFusion()
        // 12°/min 右转，VDO 每 10 s 一报，ROT 字段无值（−128）。
        for i in 0...30 {
            let t = Double(i) * 10
            f.ingest(ownAIS: ais(hdg: Int((90 + 12.0 / 60 * t).rounded()) % 360, rot: -128), source: "vdo", at: t)
        }
        let s = f.snapshot(at: 300)
        guard case .degPerMin(let r)? = s.rot?.value else { Issue.record("无 ROT 估计"); return }
        #expect(abs(r - 12) < 3, "r=\(r)")
        #expect(s.rotSigmaDegPerMin != nil)
    }

    @Test func terminalRotPreferredWhenPresent() {
        var f = OwnShipFusion()
        f.ingest(ownAIS: ais(hdg: 90, rot: -128), source: "vdo", at: 0)
        f.ingest(.rot(.init(degPerMin: 3.5, valid: true)), source: "term", at: 0.5)
        let s = f.snapshot(at: 1)
        #expect(s.rot?.origin == .terminalROT && s.rot?.value == .degPerMin(3.5))
    }

    @Test func freshnessAdaptsToMeasuredInterval() {
        var f = OwnShipFusion()
        for i in 0..<6 { f.ingest(ownAIS: ais(), source: "vdo", at: Double(i) * 2) }   // 2 s 间隔 → 门槛取下限 10 s
        #expect(f.snapshot(at: 10 + 9).position?.fresh == true)
        #expect(f.snapshot(at: 10 + 11).position?.fresh == false)
    }
}
