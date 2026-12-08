import Foundation
import Testing
@testable import S57Kit

@Suite("S57 Portrayal、SLCONS 抽稀提取与安全水域扫描")
struct PortrayalAndSLCONSTests {
    @Test("SLCONS 共线简化 ≤ 2.5 m 剔除冗余中间点")
    func simplifyCollinearSLCONS() {
        let pts = [
            Coord(lon: 121.0000, lat: 31.0000),
            Coord(lon: 121.0010, lat: 31.000005), // 偏移 < 1 m，应剔除
            Coord(lon: 121.0020, lat: 31.0000),
            Coord(lon: 121.0020, lat: 31.0010),   // 90° 拐角，必须保留
        ]
        let out = S57BerthExtractor.simplifyCollinear(pts, toleranceMeters: 2.5)
        #expect(out.count == 3)
        #expect(out.first == pts.first)
        #expect(out.last == pts.last)
    }

    @Test("NOAA 港区样例 US5CA13M.000 灯质标签与安全水域扫描")
    func noaaSamplePortrayalAndSafetyScan() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appending(path: "docs/testdata/s57/US5CA13M.000")
        let data = try Data(contentsOf: url)
        let ds = try S57Dataset(data: data, catalogue: try Catalogue.bundled())
        #expect(S57Portrayal.chineseName(for: "DRGARE").contains("疏浚区"))

        let hits = S57SafetyScanner.scan(features: ds.features, bbox: (w: -180, s: -90, e: 180, n: 90), safetyDepth: 15.0)
        #expect(!hits.isEmpty)
    }
}
