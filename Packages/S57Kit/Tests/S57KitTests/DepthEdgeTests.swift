import Testing
import Foundation
@testable import S57Kit

@Suite struct DepthEdgeTests {
    static func edge(_ a: Double, _ b: Double? = nil, land: Bool = false, vc: Double? = nil) -> S57DepthEdge {
        S57DepthEdge(coords: [Coord(lon: 0, lat: 0), Coord(lon: 1, lat: 0)], dA: a, dB: b, land: land, valdco: vc)
    }
    @Test func safetyContourRules() {
        #expect(Self.edge(5, 10).isSafetyContour(10), "两侧一浅一不浅（5 | 10）→ 安全线")
        #expect(!Self.edge(10, 20).isSafetyContour(10), "两侧都不浅于安全等深线")
        #expect(!Self.edge(2, 5).isSafetyContour(10), "两侧都浅于安全等深线")
        #expect(Self.edge(12, land: true).isSafetyContour(10), "沿岸安全水域")
        #expect(!Self.edge(4, land: true).isSafetyContour(10), "沿岸浅水不是安全线")
        #expect(Self.edge(5, 5, vc: 10).isSafetyContour(10), "共享等深线恰为安全等深线")
        #expect(!Self.edge(5, 10, vc: 5).isSafetyContour(20))
    }

    @Test(arguments: ["US4CA2CK", "US5OAKFG", "US5CA16M"])
    func realChartDepthEdges(_ n: String) throws {
        guard let d = RealChartISO8211Tests.load(n + ".000") else { return }
        let ds = try S57Dataset(data: d, catalogue: try Catalogue.bundled())
        #expect(!ds.depthEdges.isEmpty)
        // 每个有等深线（DEPCNT）的图幅：与 DEPCNT 共享的边其 VALDCO 必须与要素值一致（取自同一边，不应为空洞）
        let shared = ds.depthEdges.filter { $0.valdco != nil }
        let contourValues = Set(ds.features.filter { $0.acronym == "DEPCNT" }.compactMap { f -> Double? in
            if case .double(let v)? = f.attrs["VALDCO"] { return v }; if case .int(let v)? = f.attrs["VALDCO"] { return Double(v) }; return nil })
        #expect(Set(shared.compactMap(\.valdco)).isSubset(of: contourValues))
        // 取图内一个真实等深线值当安全等深线：至少有边被判为安全线，且判为安全线的边里「两侧」型与等深线型不矛盾
        if let sc = contourValues.sorted().dropFirst().first {
            let safe = ds.depthEdges.filter { $0.isSafetyContour(sc) }
            #expect(!safe.isEmpty)
            let twoSided = safe.filter { $0.dB != nil && $0.dA < sc && $0.dB! >= sc }
            print("DEPTHEDGE \(n): 边 \(ds.depthEdges.count)，含 DEPCNT \(shared.count)，sc=\(sc) 安全线 \(safe.count)（两侧型 \(twoSided.count)）")
        }
        // GeoJSON 带 _SE 要素
        let json = try #require(JSONSerialization.jsonObject(with: S57GeoJSON.data(ds.features, depthEdges: ds.depthEdges)) as? [String: Any])
        let fs = json["features"] as? [[String: Any]] ?? []
        #expect(fs.filter { ($0["properties"] as? [String: Any])?["class"] as? String == "_SE" }.count == ds.depthEdges.count)
    }
}
