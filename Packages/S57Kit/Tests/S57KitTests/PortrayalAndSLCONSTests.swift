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

@Suite("SLCONS 抽稀（Douglas–Peucker）误差上界")
struct SimplifyErrorBoundTests {
    private func toXY(_ c: Coord, lat0: Double, lon0: Double) -> (Double, Double) {
        let r = 6_371_000.0, rad = Double.pi / 180
        return ((c.lon - lon0) * rad * r * cos(lat0 * rad), (c.lat - lat0) * rad * r)
    }

    /// 审核 S1-5 算例：R=2000 m、点距 10 m 的 400 m 弧形码头。贪心法会把它删成一条直线（中点偏离 ≈10 m）。
    @Test("缓弯码头（R=2000 m / 400 m）抽稀后最大偏差仍 ≤ 2.5 m")
    func gentleArcStaysWithinTolerance() {
        let lat0 = 31.0, lon0 = 121.0, radius = 2000.0, step = 10.0
        let r = 6_371_000.0, rad = Double.pi / 180
        var arc: [Coord] = []
        for i in 0...40 {
            let theta = Double(i) * step / radius
            let x = radius * sin(theta), y = radius * (1 - cos(theta))
            arc.append(Coord(lon: lon0 + x / (r * cos(lat0 * rad)) / rad, lat: lat0 + y / r / rad))
        }
        let out = S57BerthExtractor.simplifyCollinear(arc, toleranceMeters: 2.5)
        #expect(out.count > 2 && out.count < arc.count)
        #expect(out.first == arc.first && out.last == arc.last)
        // 每个原始点到结果折线的最短距离 ≤ 容差（+ 平面近似余量）
        let poly = out.map { toXY($0, lat0: lat0, lon0: lon0) }
        for c in arc {
            let p = toXY(c, lat0: lat0, lon0: lon0)
            var best = Double.infinity
            for k in 0..<(poly.count - 1) {
                let a = poly[k], b = poly[k + 1]
                let dx = b.0 - a.0, dy = b.1 - a.1, len2 = dx * dx + dy * dy
                let t = len2 < 1e-12 ? 0 : max(0, min(1, ((p.0 - a.0) * dx + (p.1 - a.1) * dy) / len2))
                best = min(best, hypot(p.0 - (a.0 + t * dx), p.1 - (a.1 + t * dy)))
            }
            #expect(best <= 2.5 + 1e-6, "偏差 \(best) m 超限")
        }
    }

    @Test("闭合环（首尾同点）与两点折线不崩溃")
    func degenerateInputs() {
        let a = Coord(lon: 121, lat: 31), b = Coord(lon: 121.001, lat: 31)
        #expect(S57BerthExtractor.simplifyCollinear([a, b]) == [a, b])
        let ring = [a, b, Coord(lon: 121.001, lat: 31.001), a]
        #expect(S57BerthExtractor.simplifyCollinear(ring).count == 4)
    }
}

@Suite("S2 回归：安全扫描器大面与穿越")
struct SafetyScannerCoverageTests {
    private func shallow(_ ring: [Coord]) -> S57Feature {
        S57Feature(rcid: 1, objl: 42, acronym: "DEPARE", prim: 3, geometry: .polygon([ring]), attrs: ["DRVAL1": .double(2.0)])
    }
    @Test func polygonEnclosingBBoxIsHit() {
        let big = [Coord(lon: 0, lat: 0), Coord(lon: 10, lat: 0), Coord(lon: 10, lat: 10), Coord(lon: 0, lat: 10), Coord(lon: 0, lat: 0)]
        let hits = S57SafetyScanner.scan(features: [shallow(big)], bbox: (w: 4, s: 4, e: 5, n: 5), safetyDepth: 10)
        #expect(hits.count == 1)
    }
    @Test func edgeCrossingBBoxIsHit() {
        let tri = [Coord(lon: -5, lat: 4.5), Coord(lon: 20, lat: 4.5), Coord(lon: 20, lat: 30), Coord(lon: -5, lat: 4.5)]
        #expect(S57SafetyScanner.scan(features: [shallow(tri)], bbox: (w: 4, s: 4, e: 5, n: 5), safetyDepth: 10).count == 1)
    }
    @Test func farPolygonNotHit() {
        let far = [Coord(lon: 50, lat: 50), Coord(lon: 60, lat: 50), Coord(lon: 60, lat: 60), Coord(lon: 50, lat: 50)]
        #expect(S57SafetyScanner.scan(features: [shallow(far)], bbox: (w: 4, s: 4, e: 5, n: 5), safetyDepth: 10).isEmpty)
    }
}
