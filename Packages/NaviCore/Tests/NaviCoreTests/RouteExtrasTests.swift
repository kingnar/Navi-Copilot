import Testing
@testable import NaviCore

@Suite struct RouteExtrasTests {
    @Test func vhwDecodesStw() {
        guard case .success(let s) = NMEA.parse(NMEA.sentence(body: "IIVHW,,T,,M,6.5,N,12.0,K")),
              case .vhw(let v)? = NMEAStandardDecoder.decode(s) else { Issue.record("VHW"); return }
        #expect(v.stwKnots == 6.5 && v.headingTrue == nil)
    }

    @Test func reversedFlipsPoints() {
        let r = Route(name: "A", points: [Waypoint(lat: 1, lon: 1), Waypoint(lat: 2, lon: 2), Waypoint(lat: 3, lon: 3)])
        let v = r.reversed()
        #expect(v.points.first?.lat == 3 && v.points.last?.lat == 1)
        #expect(v.name == "A（反向）" && v.id != r.id)
    }

    @Test func samplesIncludeEndsAndAreMonotonic() {
        let r = Route(name: "A", points: [Waypoint(lat: 30, lon: 120), Waypoint(lat: 30, lon: 121), Waypoint(lat: 31, lon: 121)])
        let s = r.samples(maxCount: 6)
        #expect(s.count == 6)
        #expect(abs(s.first!.wp.lat - 30) < 1e-9 && abs(s.last!.wp.lat - 31) < 1e-9 && abs(s.last!.wp.lon - 121) < 1e-9)
        #expect(zip(s, s.dropFirst()).allSatisfy { $0.1.along > $0.0.along })
        #expect(abs(s.last!.along - r.totalMeters) < 1)
    }

    @Test func customArrivalRadiusChangesLegAdvance() {
        let r = Route(name: "A", points: [Waypoint(lat: 0, lon: 0), Waypoint(lat: 0, lon: 0.1), Waypoint(lat: 0, lon: 0.2)])
        // 距第 2 点约 0.2 nm（0.0033°≈370 m）：默认 0.05 nm 不算到达，放大到 0.5 nm 则前进
        let lon = 0.1 - 0.0033
        #expect(RouteNav.advancedLeg(r, leg: 0, lat: 0.0005, lon: lon) == 0)
        #expect(RouteNav.advancedLeg(r, leg: 0, lat: 0.0005, lon: lon, arrival: 0.5 * 1852) == 1)
    }
}
