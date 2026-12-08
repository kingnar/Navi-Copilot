import Testing
import Foundation
@testable import NaviCore

/// 全方位审核（2026-12-08）批 2 的回归测试：每条对应 `docs/review/2026-12-08-v0.9.18-full-audit.md` 的编号。
@Suite struct AuditFix0918Tests {
    private func target(sog: Double?, cog: Double?, age: Double = 0, now: Double = 1000, nav: Int? = nil) -> AISTarget {
        var t = AISTarget(mmsi: 123456789, lastSeen: now - age)
        t.lat = 31.21; t.lon = 121.5; t.sogKnots = sog; t.cogDeg = cog; t.navStatus = nav
        t.lastPositionAt = now - age
        return t
    }
    private let own = MotionState(lat: 31.2, lon: 121.5, sogKnots: 10, cogDeg: 0)

    @Test func n35_unknownMotionIsNotAssessed() {
        #expect(target(sog: nil, cog: 90).motion == nil)            // 缺 SOG：不得当静止
        #expect(target(sog: 12, cog: nil).motion == nil)            // 缺 COG 且在航：不得当朝北
        #expect(target(sog: 0.1, cog: nil).motion != nil)           // 近乎静止缺 COG：允许
        #expect(RiskAssessor.assess(own: own, targets: [target(sog: 12, cog: nil)], berthMode: false).isEmpty)
    }

    @Test func n36_staleTargetsDroppedAndFreshExtrapolated() {
        let now = 1000.0
        #expect(target(sog: 15, cog: 90, age: 300, now: now).motion(at: now) == nil)     // >180 s：过期
        let old = target(sog: 15, cog: 90, age: 120, now: now)
        let m = old.motion(at: now)!
        let moved = Geo.distanceMeters(old.lat!, old.lon!, m.lat, m.lon)
        #expect(abs(moved - Units.knotsToMps(15) * 120) < 5)                              // 外推 120 s
        #expect(target(sog: 5, cog: 0, age: -30, now: now).motion(at: now) == nil)        // 未来时间戳（时基切换）
        #expect(RiskAssessor.assess(own: own, targets: [target(sog: 15, cog: 90, age: 400, now: now)], berthMode: false, now: now).isEmpty)
    }

    @Test func n37_navStatusMooredButUnderwayIsNotSuppressed() {
        #expect(RiskAssessor.isMoored(target(sog: 0.1, cog: 0, nav: 5), distanceToNearestBerthLine: nil))
        #expect(!RiskAssessor.isMoored(target(sog: 10, cog: 0, nav: 5), distanceToNearestBerthLine: nil))
    }

    @Test func n38_frameAcrossDateLine() {
        let f = LocalFrame(lat0: 0, lon0: 179.99)
        let v = f.toENU(lat: 0, lon: -179.99)
        #expect(abs(v.e - 0.02 * 111_320) < 50)         // 约 2.2 km，而不是 4 万 km
    }

    @Test func n39_fixQualityWhitelist() {
        func gga(_ q: Int) -> Bool {
            let b = "GPGGA,120000,3112.0000,N,12130.0000,E,\(q),08,1.0,5.0,M,0,M,,"
            guard let s = try? NMEA.parse(NMEA.sentence(body: b)).get(), case .gga(let g)? = NMEAStandardDecoder.decode(s) else { return false }
            return g.valid
        }
        #expect(gga(1) && gga(2) && gga(4) && gga(5))
        #expect(!gga(0) && !gga(6) && !gga(7) && !gga(8))
        func rmc(_ mode: String) -> Bool {
            let b = "GPRMC,120000,A,3112.0000,N,12130.0000,E,5.0,90.0,010120,,,\(mode)"
            guard let s = try? NMEA.parse(NMEA.sentence(body: b)).get(), case .rmc(let r)? = NMEAStandardDecoder.decode(s) else { return false }
            return r.valid
        }
        #expect(rmc("A") && rmc("D") && !rmc("N") && !rmc("M") && !rmc("S") && !rmc("E"))
    }

    @Test func n42_coordinateRange() {
        #expect(NMEAStandardDecoder.coord("9530.000", "N", degDigits: 2) == nil)
        #expect(NMEAStandardDecoder.coord("18130.000", "E", degDigits: 3) == nil)
        #expect(NMEAStandardDecoder.coord("3112.000", "N", degDigits: 2) != nil)
    }

    @Test func n44_aisOutOfRangeRejected() {
        let p = AISPosition(type: 1, repeatIndicator: 0, mmsi: 1, navStatus: 0, rotRaw: 0, sogRaw: 10, accuracy: false,
                            lonRaw: 130 * 600_000, latRaw: 100 * 600_000, cogRaw: 100, headingRaw: 400, second: 5)
        #expect(p.latitude == nil && p.heading == nil && p.longitude == 130)
    }

    @Test func n45_assemblerSeparatesChannelsAndExpires() throws {
        var a = AISAssembler()
        func s(_ body: String) throws -> NMEASentence { try NMEA.parse(NMEA.sentence(start: "!", body: body)).get() }
        // 信道 A 的第 1 片 + 信道 B 的第 2 片（同序号）不得拼成报文
        #expect(try a.accept(s("AIVDM,2,1,3,A,AAAA,0"), at: 0) == nil)
        #expect(try a.accept(s("AIVDM,2,2,3,B,BBBB,0"), at: 1) == nil)
        // 残片超过 10 s 失效
        #expect(try a.accept(s("AIVDM,2,1,4,A,CCCC,0"), at: 0) == nil)
        #expect(try a.accept(s("AIVDM,2,2,4,A,DDDD,0"), at: 20) == nil)
        // 片数上限
        #expect(try a.accept(s("AIVDM,9,1,1,A,EEEE,0"), at: 0) == nil)
    }

    @Test func n40_n51_ukc() {
        #expect(UKC.squatM(speedKnots: 13, confined: true) > 2.5)                  // 13 kn 受限航道不再截顶
        let nan = UKC.Input(chartDepthM: 12, tideHeightM: .nan, draftM: 10, datumConfirmed: true)
        if case .unavailable = UKC.compute(nan) {} else { Issue.record("NaN 潮高必须不可用") }
        let noDraft = UKC.Input(chartDepthM: 12, tideHeightM: 1, draftM: 0, datumConfirmed: true)
        if case .unavailable = UKC.compute(noDraft) {} else { Issue.record("吃水未录入必须不可用") }
    }

    @Test func n41_velocityFilterDoesNotInventCOG() {
        var f = VelocityFilter(tauSeconds: 1.5)
        let r = f.update(sogKnots: 8, cogDeg: nil, at: 0)
        #expect(r.sogKnots == 8 && r.cogDeg == nil)
    }

    @Test func n49_trackRecorderIgnoresNaN() {
        var t = TrackRecorder(hours: 1)
        let bad = t.append(lat: .nan, lon: 121, at: 0)
        let good = t.append(lat: 31, lon: 121, at: 1)
        #expect(!bad && good)
    }
}

@Suite struct RouteRadiusAuditTests {
    /// N-10：radius=nan / inf / 负值不得入库（否则 JSONEncoder 抛错导致整库存不下）
    @Test func nonFiniteRadiusDropped() throws {
        for bad in ["nan", "inf", "-1", "0"] {
            let rtz = "<?xml version=\"1.0\"?><route xmlns=\"http://www.cirm.org/RTZ/1/1\" version=\"1.1\"><routeInfo routeName=\"R\"/><waypoints>"
                + "<waypoint id=\"1\" radius=\"\(bad)\"><position lat=\"1.25\" lon=\"103.8\"/></waypoint>"
                + "<waypoint id=\"2\"><position lat=\"1.30\" lon=\"103.9\"/></waypoint></waypoints></route>"
            let rs = try RouteImporter.parse(Data(rtz.utf8))
            #expect(rs.first?.points.first?.turnRadiusNm == nil)
        }
    }
}
