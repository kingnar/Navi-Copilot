import Testing
@testable import S57Kit

@Suite struct InteriorPointTests {
    private func ring(_ pts: [(Double, Double)]) -> [Coord] { pts.map { Coord(lon: $0.0, lat: $0.1) } }

    @Test func squareCentre() {
        // 逆时针外环
        let sq = ring([(0, 0), (4, 0), (4, 4), (0, 4), (0, 0)])
        let p = S57GeoJSON.interiorPoint([sq])!
        #expect(abs(p.lon - 2) < 1e-9)
    }
    @Test func concaveStaysInside() {
        // U 形：包围盒中心在缺口里
        let u = ring([(0, 0), (6, 0), (6, 6), (4, 6), (4, 2), (2, 2), (2, 6), (0, 6), (0, 0)])
        let p = S57GeoJSON.interiorPoint([u])!
        #expect(S57GeoJSON.contains(u, p))
    }
    @Test func avoidsHole() {
        let outer = ring([(0, 0), (10, 0), (10, 10), (0, 10), (0, 0)])
        let hole = ring([(2, 2), (2, 8), (8, 8), (8, 2), (2, 2)])      // 顺时针内环
        let p = S57GeoJSON.interiorPoint([outer, hole])!
        #expect(S57GeoJSON.contains(outer, p) && !S57GeoJSON.contains(hole, p))
    }

    @Test func lineMidpoint() {
        let l = ring([(0, 0), (4, 0), (4, 4)])      // 总长 8，中点在 (4, 0)
        let m = S57GeoJSON.lineMidpoint([l])!
        #expect(abs(m.lon - 4) < 1e-9 && abs(m.lat) < 1e-9)
        let short = ring([(0, 0), (1, 0)])
        #expect(S57GeoJSON.lineMidpoint([short, l])!.lon == 4, "取最长的线")
    }
}
