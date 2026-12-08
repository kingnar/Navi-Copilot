import Testing
import Foundation
@testable import NaviCore

private func sentence(_ body: String) -> NMEASentence {
    guard case .success(let s) = NMEA.parse(NMEA.sentence(body: body)) else { fatalError("bad test sentence") }
    return s
}

@Suite struct SourceHealthTests {
    @Test func ratesAndCounts() {
        var h = SourceHealth()
        for i in 0..<6 { h.record(sentence("GPHDT,10.0,T"), source: "plug", at: Double(i)) }   // 1 Hz
        let r = h.rows(at: 6).first { $0.key == "plug/GPHDT" }
        #expect(r?.count == 6)
        #expect(abs((r?.rateHz ?? 0) - 1) < 1e-9)
        #expect(abs((r?.ageSeconds ?? 0) - 1) < 1e-9)
    }
    @Test func checksumAlarmNeedsBothCountAndRatio() {
        var h = SourceHealth()
        for i in 0..<200 { h.record(sentence("GPHDT,10.0,T"), source: "p", at: Double(i) * 0.5) }
        for i in 0..<9 { h.recordBad(at: 50 + Double(i)) }
        #expect(!h.checksumAlarm(at: 100))               // 9 条 < 10
        h.recordBad(at: 60)
        #expect(!h.checksumAlarm(at: 100))               // 10 / 210 ≈ 4.8% < 5%
        for i in 0..<5 { h.recordBad(at: 61 + Double(i)) }
        #expect(h.checksumAlarm(at: 100))                // 15 / 215 ≈ 7%
        #expect(!h.checksumAlarm(at: 1000))              // 超出 5 min 窗口
    }
    @Test func proprietaryCountedAndHinted() {
        var h = SourceHealth()
        h.record(sentence("PKSNTEK,1,2"), source: "p", at: 0)
        #expect(h.proprietary["KSNTEK"] == 1)
        #expect(ProprietaryRegistry.manufacturer(of: "KSNTEK")?.contains("KSNTEK") == true)
        #expect(ProprietaryRegistry.manufacturer(of: "XYZ") == nil)
    }
}

@Suite struct GSTTests {
    @Test func decodesSigmas() {
        let s = sentence("GPGST,172814.0,0.006,0.023,0.020,273.6,0.023,0.020,0.031")
        guard case .gst(let g)? = NMEAStandardDecoder.decode(s) else { Issue.record("GST"); return }
        #expect(g.latSigma == 0.023 && g.lonSigma == 0.020 && g.rmsMeters == 0.006)
    }
    @Test func ggaQualityText() {
        let g = NMEAData.GGA(utc: nil, latitude: 1, longitude: 1, quality: 4, satellites: nil, hdop: nil, altitude: nil)
        #expect(g.qualityText == "RTK 固定")
    }
}

@Suite struct CrossCheckTests {
    private func vdo(lat: Double, hdg: Int) -> AISPosition {
        AISPosition(type: 1, repeatIndicator: 0, mmsi: 1, navStatus: 0, rotRaw: 0, sogRaw: 0, accuracy: true,
                    lonRaw: Int((121.5 * 600_000).rounded()), latRaw: Int((lat * 600_000).rounded()), cogRaw: 0, headingRaw: hdg, second: 1)
    }
    private func rmc(lat: Double) -> NMEAData {
        .rmc(.init(utc: nil, date: nil, statusA: true, latitude: lat, longitude: 121.5, sogKnots: 0, cogTrue: 0, magneticVariation: nil, mode: "A"))
    }
    @Test func positionMismatchOnlyWhenBothFresh() {
        var f = OwnShipFusion()
        f.ingest(rmc(lat: 31.2), source: "g", at: 0)
        f.ingest(ownAIS: vdo(lat: 31.2 + 0.002, hdg: 90), source: "v", at: 0)      // ≈ 222 m
        let issues = f.crossCheck(at: 1)
        #expect(issues.contains { if case .positionMismatch(let m) = $0 { return m > 200 && m < 240 } else { return false } })
        #expect(f.crossCheck(at: 100).isEmpty)                                    // 都过期不报
    }
    @Test func closePositionsAreQuiet() {
        var f = OwnShipFusion()
        f.ingest(rmc(lat: 31.2), source: "g", at: 0)
        f.ingest(ownAIS: vdo(lat: 31.2 + 0.0002, hdg: 90), source: "v", at: 0)    // ≈ 22 m
        #expect(f.crossCheck(at: 1).isEmpty)
    }
    @Test func headingMismatchWrapsAround() {
        var f = OwnShipFusion()
        f.ingest(ownAIS: vdo(lat: 31.2, hdg: 358), source: "v", at: 0)
        f.ingest(.hdt(.init(headingTrue: 8)), source: "gyro", at: 0)             // 差 10°（跨 0°）
        #expect(f.crossCheck(at: 1).contains(.headingMismatch(degrees: 10)))
        // 默认启用高频 NMEA 真艏向（HDT/THS）优先于 VDO
        #expect(f.snapshot(at: 1).heading?.origin == .nmeaHeading)
    }
}

@Suite struct RotBiasCheckTests {
    /// 稳向：艏向 90° 恒定（VDO 1° 量化），终端 ROT 带固定零偏。
    private func feed(bias: Double, seconds: Double, headingDriftPerMin: Double = 0, step: Double = 10) -> RotBiasCheck {
        var c = RotBiasCheck()
        var t = 0.0
        while t <= seconds {
            let h = (90 + headingDriftPerMin * t / 60).rounded()
            c.addHeading(h, at: t)
            c.addROT(headingDriftPerMin + bias + (Int(t) % 2 == 0 ? 0.1 : -0.1), at: t)
            t += step
        }
        return c
    }
    @Test func insufficientWindowKeepsCollecting() {
        let c = feed(bias: 0.5, seconds: 40)
        guard case .collecting(let why) = c.evaluate(at: 40) else { Issue.record("应在收集"); return }
        #expect(why.contains { $0.contains("窗口不足") })
    }
    @Test func convergesAndEstimatesBias() {
        let c = feed(bias: 0.6, seconds: 120)
        guard case .converged(let b, let ci, let ok) = c.evaluate(at: 120) else { Issue.record("应收敛：\(c.evaluate(at: 120))"); return }
        #expect(abs(b - 0.6) < 0.15)
        #expect(ci <= 0.5)
        #expect(ok)
    }
    @Test func largeBiasFlagged() {
        let c = feed(bias: 2.5, seconds: 120)
        guard case .converged(let b, _, let ok) = c.evaluate(at: 120) else { Issue.record("应收敛"); return }
        #expect(b > 2 && !ok)
    }
    @Test func turningShipIsNotSteady() {
        let c = feed(bias: 0, seconds: 120, headingDriftPerMin: 12)             // 2 min 转 24°
        guard case .collecting(let why) = c.evaluate(at: 120) else { Issue.record("转首应不收敛"); return }
        #expect(why.contains { $0.contains("转首过大") })
    }
    @Test func tooFewSamples() {
        let c = feed(bias: 0, seconds: 120, step: 40)                            // 4 个样本
        guard case .collecting(let why) = c.evaluate(at: 120) else { Issue.record("样本少应不收敛"); return }
        #expect(why.contains { $0.contains("样本不足") })
    }
    @Test func wrapAcrossNorthIsContinuous() {
        var c = RotBiasCheck()
        for (i, h) in [359.0, 0, 1, 359, 0, 1, 0, 359, 0, 1].enumerated() { c.addHeading(h, at: Double(i) * 14); c.addROT(0, at: Double(i) * 14) }
        if case .collecting(let why) = c.evaluate(at: 126) { #expect(!why.contains { $0.contains("转首过大") }) }
    }
}

@Suite struct OwnVesselFinderTests {
    private func tgt(_ mmsi: Int, lat: Double, hdg: Double, type: Int? = 70, seen: Double = 0) -> AISTarget {
        var t = AISTarget(mmsi: mmsi, lastSeen: seen); t.lat = lat; t.lon = 121.5; t.headingDeg = hdg; t.shipType = type; return t
    }
    @Test func picksNearestSimilarHeadingNonTug() {
        let list = [tgt(1, lat: 31.2005, hdg: 92), tgt(2, lat: 31.2002, hdg: 95, type: 52), tgt(3, lat: 31.2001, hdg: 200),
                    tgt(4, lat: 31.25, hdg: 90), tgt(5, lat: 31.2003, hdg: 88)]
        let c = OwnVesselFinder.candidate(ownLat: 31.2, ownLon: 121.5, ownHeadingDeg: 90, targets: list, now: 5)
        #expect(c?.mmsi == 5)         // 2 是拖轮、3 航向差大、4 太远；1 与 5 中 5 更近
    }
    @Test func staleTargetsIgnored() {
        let c = OwnVesselFinder.candidate(ownLat: 31.2, ownLon: 121.5, ownHeadingDeg: 90, targets: [tgt(1, lat: 31.2003, hdg: 90)], now: 500)
        #expect(c == nil)
    }
    @Test func adoptRemovesFromStore() {
        var s = AISTargetStore()
        s.ingest(.position(AISPosition(type: 1, repeatIndicator: 0, mmsi: 7, navStatus: 0, rotRaw: 0, sogRaw: 0, accuracy: true,
                                       lonRaw: 1, latRaw: 1, cogRaw: 0, headingRaw: 0, second: 1)), at: 0)
        #expect(s.targets[7] != nil)
        _ = s.adoptAsOwn(mmsi: 7)
        #expect(s.targets[7] == nil && s.ownMMSI == 7)
    }
}
