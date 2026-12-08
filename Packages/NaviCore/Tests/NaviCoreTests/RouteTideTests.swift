import Testing
import Foundation
@testable import NaviCore

private func nm(_ x: Double) -> Double { x * 1852 }

@Suite struct TideConsistencyTests {
    /// 黄金值由 weather-briefing 原 `HarmonicTideEngine.predictAstronomicalTideCm` 源码直接编译运行得到（同站同刻）。
    static let golden: [(String, Double, Double)] = [
        ("T001", 946684800, 208.4), ("T001", 1700000000, 74.6), ("T001", 1796600000, 188.5), ("T001", 1800010817, 156.6), ("T001", 1780000123, 21.6),
        ("T022", 946684800, 135.8), ("T022", 1700000000, 111.7), ("T022", 1796600000, 117.3), ("T022", 1800010817, 109.7), ("T022", 1780000123, 37.5),
        ("T051", 946684800, 148.2), ("T051", 1700000000, 483.0), ("T051", 1796600000, 293.4), ("T051", 1800010817, 181.2), ("T051", 1780000123, 434.8),
        ("T197", 946684800, 240.8), ("T197", 1700000000, 440.7), ("T197", 1796600000, 299.4), ("T197", 1800010817, 204.1), ("T197", 1780000123, 198.0),
    ]
    @Test func matchesOriginalEngine() throws {
        let st = try TideDatabase.bundled()
        #expect(st.count == 37)
        for (code, t, cm) in Self.golden {
            let s = try #require(st.first { $0.portCode == code })
            #expect(HarmonicTide.predictCm(s, unixSec: t) == cm, "\(code) @\(t)")
        }
    }
    @Test func stationPositionsParse() throws {
        let st = try TideDatabase.bundled()
        #expect(st.allSatisfy { $0.position != nil })
        let dandong = try #require(st.first { $0.portCode == "T001" }?.position)
        #expect(abs(dandong.lat - (40 + 7 / 60.0)) < 1e-9 && abs(dandong.lon - (124 + 24 / 60.0)) < 1e-9)
    }
    @Test func nearestStationRespectsRange() throws {
        let st = try TideDatabase.bundled()
        let dl = try #require(TideDatabase.nearest(to: 38.87, 121.69, in: st))
        #expect(dl.0.portName.contains("大连") && dl.1 < 5)
        #expect(TideDatabase.nearest(to: 0, 0, in: st) == nil)
    }
    @Test func extremesAlternateAndAreSpacedAboutSixHours() throws {
        let s = try #require(try TideDatabase.bundled().first { $0.portCode == "T051" })
        let ex = HarmonicTide.extremes(s, from: 1_796_600_000, to: 1_796_600_000 + 86400 * 2)
        #expect(ex.count >= 6)
        for (a, b) in zip(ex, ex.dropFirst()) {
            #expect(a.isHigh != b.isHigh)
            let dh = (b.unixSec - a.unixSec) / 3600
            #expect(dh > 3 && dh < 10)
            if a.isHigh { #expect(a.heightCm > b.heightCm) } else { #expect(a.heightCm < b.heightCm) }
        }
    }
}

@Suite struct UKCTests {
    @Test func datumMustBeConfirmed() {
        let i = UKC.Input(chartDepthM: 12, tideHeightM: 2, draftM: 10, datumConfirmed: false)
        #expect(UKC.compute(i) == .datumUnconfirmed)
    }
    @Test func subtractsEveryTerm() {
        let i = UKC.Input(chartDepthM: 12, tideHeightM: 2.5, draftM: 10, squatM: 0.4, waveAllowanceM: 0.3, tideRmseM: 0.2, datumConfirmed: true)
        guard case .clearance(let m, let pct) = UKC.compute(i) else { Issue.record("应有结果"); return }
        #expect(abs(m - 3.6) < 1e-9)          // 12 + 2.5 − 10 − 0.4 − 0.3 − 0.2
        #expect(abs(pct - 36) < 1e-9)
    }
    @Test func squatMatchesBarrassAsInOriginal() {
        #expect(UKC.squatM(speedKnots: 0.2) == 0)
        #expect(abs(UKC.squatM(speedKnots: 10) - 0.81 * 100 / 50) < 1e-12)          // 受限航道
        #expect(abs(UKC.squatM(speedKnots: 10, confined: false) - 0.81) < 1e-12)
        #expect(abs(UKC.squatM(speedKnots: 60) - 0.81 * 3600 / 50) < 1e-9)           // 不再截顶（N-40）
    }
}

@Suite struct GeoTests {
    @Test func alongMeridianOneMileEastIsOneMileXTE() {
        // 沿子午线向北的航段，赤道上向东 1 nm：右舷 +，XTE ≈ 1 nm
        let r = Geo.crossAlong(from: (0, 0), to: (1, 0), point: (0, 1.0 / 60))
        #expect(abs(r.xte - 1852) < 3)
        #expect(abs(r.along) < 3)
        let l = Geo.crossAlong(from: (0, 0), to: (1, 0), point: (0, -1.0 / 60))
        #expect(l.xte < -1840)
    }
    @Test func alongTrackAheadAndBehind() {
        let ahead = Geo.crossAlong(from: (0, 0), to: (1, 0), point: (0.5, 0))
        #expect(abs(ahead.along - 0.5 * 111_194.9) < 50 && abs(ahead.xte) < 1)
        let behind = Geo.crossAlong(from: (0, 0), to: (1, 0), point: (-0.1, 0))
        #expect(behind.along < 0)
    }
    @Test func distanceAndBearing() {
        #expect(abs(Geo.distanceMeters(0, 0, 0, 1) - 111_194.9) < 5)
        #expect(abs(Geo.bearing(0, 0, 1, 0) - 0) < 1e-9)
        #expect(abs(Geo.bearing(0, 0, 0, 1) - 90) < 1e-9)
        #expect(abs(Geo.bearing(0, 0, -1, 0) - 180) < 1e-9)
    }
}

@Suite struct RouteNavTests {
    // 沿子午线向北的三点航线：A(0,0) → B(0.1,0) → C(0.1,0.1)
    let r = Route(name: "t", points: [Waypoint(name: "A", lat: 0, lon: 0), Waypoint(name: "B", lat: 0.1, lon: 0), Waypoint(name: "C", lat: 0.1, lon: 0.1)])

    @Test func xteDtgEta() throws {
        let p = try #require(RouteNav.evaluate(r, leg: 0, lat: 0.05, lon: 0.0005, sogKnots: 10))
        #expect(p.xteMeters > 50 && p.xteMeters < 60)                          // 0.0005° ≈ 55.6 m，向东 = 右舷
        let toB = Geo.distanceMeters(0.05, 0.0005, 0.1, 0)
        #expect(abs(p.distanceToNextMeters - toB) < 1e-6)
        #expect(abs(p.remainingMeters - (toB + r.totalMeters - Geo.distanceMeters(0, 0, 0.1, 0))) < 1e-6)
        let eta = try #require(p.etaSeconds)
        #expect(abs(eta - p.remainingMeters / (10 * 1852 / 3600)) < 1e-6)
        #expect(abs(p.legBearingDeg) < 1e-9)
        #expect(!p.arrived)
    }
    @Test func slowShipHasNoETA() throws {
        #expect(try #require(RouteNav.evaluate(r, leg: 0, lat: 0.05, lon: 0, sogKnots: 0.5)).etaSeconds == nil)
        #expect(try #require(RouteNav.evaluate(r, leg: 0, lat: 0.05, lon: 0, sogKnots: nil)).etaSeconds == nil)
    }
    @Test func legAdvancesWhenNearOrPastWaypoint() {
        #expect(RouteNav.advancedLeg(r, leg: 0, lat: 0.05, lon: 0) == 0)
        #expect(RouteNav.advancedLeg(r, leg: 0, lat: 0.0999, lon: 0) == 1)     // 距 B ≈ 11 m < 0.05 nm
        #expect(RouteNav.advancedLeg(r, leg: 0, lat: 0.101, lon: 0.002) == 1)  // 已越过 B 的垂线
        #expect(RouteNav.advancedLeg(r, leg: 1, lat: 0.1, lon: 0.2) == 1)      // 最后一段不再前进
    }
    @Test func arrivalOnlyOnLastLeg() throws {
        #expect(try #require(RouteNav.evaluate(r, leg: 0, lat: 0.0999, lon: 0, sogKnots: 5)).arrived == false)
        #expect(try #require(RouteNav.evaluate(r, leg: 1, lat: 0.1, lon: 0.0999, sogKnots: 5)).arrived)
    }
    @Test func invalidLegIsNil() {
        #expect(RouteNav.evaluate(r, leg: 2, lat: 0, lon: 0, sogKnots: 1) == nil)
        #expect(RouteNav.evaluate(Route(name: "x", points: []), leg: 0, lat: 0, lon: 0, sogKnots: 1) == nil)
    }
}

@Suite struct XTEAlarmTests {
    @Test func firesOnceThenRepeatsAfterInterval() {
        var a = XTEAlarm()
        let big = nm(0.1)
        let r0 = a.check(xteMeters: big, sogKnots: 5, at: 0)
        let r1 = a.check(xteMeters: big, sogKnots: 5, at: 60)
        let r2 = a.check(xteMeters: -big, sogKnots: 5, at: 121)             // 两侧都算
        #expect(r0 && !r1 && r2)
    }
    @Test func silentWhenSlowOrInside() {
        var a = XTEAlarm()
        let slow = a.check(xteMeters: nm(0.1), sogKnots: 0.5, at: 0)
        let inside = a.check(xteMeters: nm(0.01), sogKnots: 5, at: 1)
        let fire = a.check(xteMeters: nm(0.1), sogKnots: 5, at: 2)
        _ = a.check(xteMeters: 0, sogKnots: 5, at: 3)                          // 回到限内后复位
        let again = a.check(xteMeters: nm(0.1), sogKnots: 5, at: 4)
        #expect(!slow && !inside && fire && again)
    }
}

@Suite struct RouteImportTests {
    static let gpx = """
    <?xml version="1.0"?><gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">
    <rte><name>进港</name><rtept lat="31.2" lon="121.5"><name>P1</name></rtept><rtept lat="31.25" lon="121.55"/></rte>
    <trk><name>轨迹</name><trkseg><trkpt lat="30" lon="120"/><trkpt lat="30.1" lon="120.1"/></trkseg></trk></gpx>
    """
    static let rtz = """
    <?xml version="1.0" encoding="UTF-8"?><route xmlns="http://www.cirm.org/RTZ/1/1" version="1.1">
    <routeInfo routeName="Test RTZ"/><waypoints>
    <waypoint id="1" name="WP1"><position lat="1.25" lon="103.8"/></waypoint>
    <waypoint id="2" name="WP2"><position lat="1.30" lon="103.9"/></waypoint></waypoints></route>
    """
    @Test func parsesGPXRouteAndTrack() throws {
        let rs = try RouteImporter.parse(Data(Self.gpx.utf8))
        #expect(rs.count == 2)
        #expect(rs[0].name == "进港" && rs[0].points.count == 2 && rs[0].points[0].name == "P1" && rs[0].points[1].lon == 121.55)
        #expect(rs[1].name == "轨迹" && rs[1].points.count == 2)
    }
    @Test func parsesRTZ() throws {
        let rs = try RouteImporter.parse(Data(Self.rtz.utf8))
        #expect(rs.count == 1 && rs[0].name == "Test RTZ" && rs[0].points.map(\.name) == ["WP1", "WP2"] && rs[0].points[1].lat == 1.30)
    }
    @Test func rejectsHostileInput() {
        #expect(throws: RouteImportError.zipNotSupported) { try RouteImporter.parse(Data([0x50, 0x4B, 3, 4, 0])) }
        #expect(throws: RouteImportError.tooLarge) { try RouteImporter.parse(Data(count: RouteImporter.maxBytes + 1)) }
        let bomb = "<?xml version=\"1.0\"?><!DOCTYPE lolz [<!ENTITY a \"aaaa\">]><gpx><rte><rtept lat=\"1\" lon=\"1\"/><rtept lat=\"2\" lon=\"2\"/></rte></gpx>"
        #expect(throws: RouteImportError.notXML) { try RouteImporter.parse(Data(bomb.utf8)) }
        let bad = "<gpx><rte><rtept lat=\"95\" lon=\"1\"/><rtept lat=\"2\" lon=\"2\"/></rte></gpx>"
        #expect(throws: RouteImportError.invalidCoordinate) { try RouteImporter.parse(Data(bad.utf8)) }
        #expect(throws: RouteImportError.noWaypoints) { try RouteImporter.parse(Data("<gpx><rte><rtept lat=\"1\" lon=\"1\"/></rte></gpx>".utf8)) }
    }
    @Test func pointCapEnforced() {
        var s = "<gpx><rte>"
        for i in 0..<(RouteImporter.maxPoints + 5) { s += "<rtept lat=\"1\" lon=\"\(Double(i) / 10000)\"/>" }
        s += "</rte></gpx>"
        #expect(throws: RouteImportError.tooManyWaypoints) { try RouteImporter.parse(Data(s.utf8)) }
    }
}

@Suite struct LunarTideTests {
    private func d(_ y: Int, _ m: Int, _ day: Int) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c.date(from: DateComponents(year: y, month: m, day: day, hour: 12))!
    }
    @Test func springFestival2026IsFirstDayOfFirstMonth() {
        let i = LunarTide.info(for: d(2026, 2, 17))
        #expect(i.lunarMonth == 1 && i.lunarDay == 1 && !i.isLeapMonth)
        #expect(i.strength == .spring)
        #expect(i.lunarText == "农历正月初一")
    }
    @Test func lanternFestival2026IsFifteenth() {
        let i = LunarTide.info(for: d(2026, 3, 3))
        #expect(i.lunarDay == 15 && i.moonPhaseName == "望月" && i.strength == .spring)
    }
    @Test func strengthTable() {
        #expect(LunarTide.strength(month: 3, day: 2) == .superSpring)
        #expect(LunarTide.strength(month: 8, day: 19) == .superSpring)
        #expect(LunarTide.strength(month: 3, day: 19) == .spring)
        #expect(LunarTide.strength(month: 5, day: 8) == .neap)
        #expect(LunarTide.strength(month: 5, day: 12) == .moderate)
    }
}
