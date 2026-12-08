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

    @Test func nmeaHeadingEnabledByDefaultCanBeDisabled() {
        var g = OwnShipFusion()
        g.ingest(.hdt(.init(headingTrue: 45)), source: "gyro", at: 0)
        #expect(g.snapshot(at: 0.5).heading?.origin == .nmeaHeading)
        var cfg = FusionConfig(); cfg.useNMEAHeading = false
        var f = OwnShipFusion(config: cfg)
        f.ingest(.hdt(.init(headingTrue: 45)), source: "plug", at: 0)
        #expect(f.snapshot(at: 0.5).heading == nil)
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

    @Test func velocityFilterRejectsSingleSpikeAndAcceptsConfirmedStep() {
        var vf = VelocityFilter(tauSeconds: 0)
        _ = vf.update(sogKnots: 2.0, cogDeg: 0, at: 0)
        // 单帧突变 5.0 kn（> 1.5 kn）→ 暂存拒绝
        let r1 = vf.update(sogKnots: 5.0, cogDeg: 0, at: 1)
        #expect(abs((r1.sogKnots ?? 0) - 2.0) < 0.01)
        // 下一帧回到正常 2.1 kn → 丢弃毛刺
        let r2 = vf.update(sogKnots: 2.1, cogDeg: 0, at: 2)
        #expect(abs((r2.sogKnots ?? 0) - 2.1) < 0.01)
        // 连续两帧确认 6.0 kn → 采纳
        _ = vf.update(sogKnots: 6.0, cogDeg: 0, at: 3)
        let r3 = vf.update(sogKnots: 6.1, cogDeg: 0, at: 4)
        #expect(abs((r3.sogKnots ?? 0) - 6.1) < 0.01)
    }

    @Test func ggaOnlyPositionStreamFallsBackToOLSVelocity() {
        var f = OwnShipFusion()
        // 仅输入 GGA，以 ~6 kn（约 3.086 m/s）向正北航行 6 s
        let mPerDegLat = 111_132.954
        for i in 0...6 {
            let t = Double(i)
            let lat = 31.2 + (3.0866 * t) / mPerDegLat
            f.ingest(.gga(.init(utc: nil, latitude: lat, longitude: 121.5, quality: 4, satellites: 12, hdop: 0.8, altitude: 0)),
                     source: "rtk", at: t)
        }
        let s = f.snapshot(at: 6.5)
        #expect(s.velocity?.fresh == true)
        #expect(abs((s.velocity?.value.sogKnots ?? 0) - 6.0) < 0.2)
        #expect(abs((s.velocity?.value.cogTrue ?? 999)) < 2.0)
    }

    @Test func gllAndHdgDecodeAndFuse() {
        func nmea(_ body: String) -> String {
            let cs = body.utf8.reduce(0, ^)
            return "$\(body)*" + String(format: "%02X", cs)
        }
        var cfg = FusionConfig(); cfg.useNMEAHeading = true
        var f = OwnShipFusion(config: cfg)
        let gll = NMEA.parse(nmea("GPGLL,3112.0000,N,12130.0000,E,120000,A,A"))
        if case .success(let s) = gll, let d = NMEAStandardDecoder.decode(s) { f.ingest(d, source: "gnss", at: 0) }
        let hdg = NMEA.parse(nmea("HCHDG,095.0,1.0,E,4.0,W"))
        if case .success(let s) = hdg, let d = NMEAStandardDecoder.decode(s) { f.ingest(d, source: "mag", at: 0) }
        let snap = f.snapshot(at: 0.5)
        #expect(snap.position?.fresh == true)
        #expect(abs((snap.heading?.value ?? 0) - 92.0) < 0.5)
    }

    @Test func rotSmootherAndBoundedExtrapolator() {
        var rs = RotSmoother()
        let v1 = rs.update(rawRotDegPerMin: 10, ageSeconds: 0.5, at: 0)
        #expect(v1 == 10 && rs.isTurning)
        let v2 = rs.update(rawRotDegPerMin: 0, ageSeconds: 0.5, at: 3.0)
        #expect(v2 > 3.0 && v2 < 4.5)
        // 时龄超过 15 s 归零
        let v3 = rs.update(rawRotDegPerMin: 10, ageSeconds: 16, at: 4.0)
        #expect(v3 == 0 && !rs.isTurning)

        let ext = DisplayExtrapolator.extrapolate(lat: 31.2, lon: 121.5, sogKnots: 10, cogDeg: 0,
                                                  headingDeg: 0, rotDegPerMin: 0, ageSeconds: 10.0, maxSeconds: 2.5)
        #expect(ext.lat > 31.2)
    }
}

/// 审核 S0-1：回放日志时基（单调秒可达数千）与本机时钟切换后，来自「未来」的观测不得被当成新鲜。
@Suite struct FreshnessFutureStampTests {
    @Test func negativeAgeBeyondToleranceIsNotFresh() {
        #expect(Freshness.isFresh(age: 0, isVDO: false, medianInterval: 1))
        #expect(Freshness.isFresh(age: -0.5, isVDO: false, medianInterval: 1))      // 容忍内的跨源打戳误差
        #expect(!Freshness.isFresh(age: -1.5, isVDO: false, medianInterval: 1))
        #expect(!Freshness.isFresh(age: -7000, isVDO: true, medianInterval: 10))
        #expect(!Freshness.isFresh(age: 4, isVDO: false, medianInterval: 1))        // 仍保留原过期判定
    }

    @Test func replayTimebaseLeftoverIsFlaggedStaleAfterClockSwitch() {
        // 模拟：回放把观测打在单调秒 7200 附近，结束后 `now` 回到本机时钟 120 s，且管线没清。
        var f = OwnShipFusion()
        f.ingest(rmc(31.2, 121.5), source: "plug", at: 7200)
        f.ingest(ownAIS: ais(), source: "vdo", at: 7200)
        let s = f.snapshot(at: 120)
        #expect(s.position?.fresh == false)
        #expect(s.heading?.fresh == false)
        #expect(s.latestGNSSPosition == nil && s.latestAISPosition == nil)
        #expect(f.crossCheck(at: 120).isEmpty)
    }

    @Test func normalForwardTimeStillFresh() {
        var f = OwnShipFusion()
        f.ingest(rmc(31.2, 121.5), source: "plug", at: 100)
        #expect(f.snapshot(at: 100.5).position?.fresh == true)
    }
}

@Suite("S2 回归：磁航向参考过期与锚位推算")
struct MagneticAndAnchorGuardTests {
    @Test func staleMagneticHeadingNotShown() {
        var f = OwnShipFusion()
        f.ingest(.hdm(.init(magneticHeading: 123.0)), source: "plug", at: 100)
        #expect(f.snapshot(at: 105).latestMagneticHeading == 123.0)
        #expect(f.snapshot(at: 100 + OwnShipFusion.magneticHeadingMaxAge + 1).latestMagneticHeading == nil)
    }
    @Test func dropPointNeedsHeading() {
        #expect(AnchorWatch.dropPointIfHeadingKnown(lat: 31, lon: 121, headingDeg: nil, toBow: 100) == nil)
        #expect(AnchorWatch.dropPointIfHeadingKnown(lat: 31, lon: 121, headingDeg: 0, toBow: 100) != nil)
    }
}
