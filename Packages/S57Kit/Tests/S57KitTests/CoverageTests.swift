import Testing
import Foundation
@testable import S57Kit

@Suite struct CoverageTests {
    static func poly(_ pts: [(Double, Double)]) -> [Coord] { pts.map { Coord(lon: $0.0, lat: $0.1) } }
    static func covr(_ rings: [[Coord]], catcov: Int?) -> S57Feature {
        S57Feature(rcid: 1, objl: 302, acronym: "M_COVR", prim: 3, geometry: .polygon(rings), attrs: catcov.map { ["CATCOV": .int($0)] } ?? [:])
    }

    @Test func holesAndUncovered() {
        let outer = Self.poly([(0, 0), (10, 0), (10, 10), (0, 10), (0, 0)])
        let hole = Self.poly([(4, 4), (4, 6), (6, 6), (6, 4), (4, 4)])        // 内环（洞）
        let gap = Self.poly([(8, 8), (9.5, 8), (9.5, 9.5), (8, 9.5), (8, 8)])  // CATCOV=2 无数据区
        let cov = S57Coverage(features: [Self.covr([outer, hole], catcov: 1), Self.covr([gap], catcov: 2)])!
        #expect(cov.contains(lon: 1, lat: 1))
        #expect(!cov.contains(lon: 5, lat: 5), "内环（洞）内无数据")
        #expect(!cov.contains(lon: 9, lat: 9), "CATCOV=2 区域无数据")
        #expect(!cov.contains(lon: 11, lat: 5) && !cov.contains(lon: -1, lat: 5))
    }
    @Test func missingCATCOVTreatedAsCovered_andNoMCOVRIsNil() {
        let sq = Self.poly([(0, 0), (1, 0), (1, 1), (0, 1), (0, 0)])
        #expect(S57Coverage(features: [Self.covr([sq], catcov: nil)])?.contains(lon: 0.5, lat: 0.5) == true)
        #expect(S57Coverage(features: []) == nil)
        #expect(S57Coverage(features: [Self.covr([sq], catcov: 2)]) == nil, "只有无数据区时没有有效覆盖")
    }
    @Test func codableRoundTrip() throws {
        let sq = Self.poly([(0, 0), (1, 0), (1, 1), (0, 1), (0, 0)])
        let c = S57Coverage(features: [Self.covr([sq], catcov: 1)])!
        #expect(try JSONDecoder().decode(S57Coverage.self, from: try JSONEncoder().encode(c)) == c)
    }

    @Test(arguments: ["US3CA1GF", "US4CA2BK", "US4CA2CK", "US5CA16M", "US5OAKEI", "US5OAKFF", "US5OAKFG", "US5OAKFH"])
    func realChartCoverage(_ n: String) throws {
        guard let d = RealChartISO8211Tests.load(n + ".000") else { return }
        let ds = try S57Dataset(data: d, catalogue: try Catalogue.bundled())
        let cov = try #require(S57Coverage(features: ds.features), "\(n) 应有 M_COVR")
        // 图幅里每个水深面的代表点都应落在覆盖内（覆盖范围 ⊇ 数据范围）
        var checked = 0, outside = 0
        for f in ds.features where f.acronym == "DEPARE" {
            guard case .polygon(let rings)? = f.geometry, let r = rings.first, r.count > 3 else { continue }
            let c = r[0]; checked += 1
            // 取环顶点稍向重心内移，避免正好压在边界上
            let cx = r.map(\.lon).reduce(0, +) / Double(r.count), cy = r.map(\.lat).reduce(0, +) / Double(r.count)
            if !cov.contains(lon: c.lon * 0.999 + cx * 0.001, lat: c.lat * 0.999 + cy * 0.001) { outside += 1 }
        }
        #expect(checked > 0)
        #expect(Double(outside) / Double(max(checked, 1)) < 0.02, "\(n): \(outside)/\(checked) 个水深面顶点在 M_COVR 之外")
        // 外包框外必然在覆盖外
        let lons = cov.covered.flatMap { $0.rings[0].enumerated().filter { $0.offset % 2 == 0 }.map(\.element) }
        #expect(!cov.contains(lon: (lons.min() ?? 0) - 1, lat: 0))
        print("COVERAGE \(n): \(cov.covered.count) 个有数据面，\(cov.uncovered.count) 个无数据面，水深面 \(checked)，覆盖外 \(outside)")
    }
}
