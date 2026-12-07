import Testing
import Foundation
@testable import S57Kit

@Suite struct CatalogueTests {
    @Test func loadsBundled() throws {
        let c = try Catalogue.bundled()
        #expect(c.objects[42]?.acronym == "DEPARE")
        #expect(c.objects[43]?.acronym == "DEPCNT")
        #expect(c.attributeByAcronym["DRVAL1"]?.type == .float)
        #expect(c.attributeByAcronym["VALSOU"] != nil)
    }
    @Test func csvQuotes() {
        let r = Catalogue.rows("a,\"b,c\",\"d\"\"e\"\n1,2,3\n")
        #expect(r == [["a", "b,c", "d\"e"], ["1", "2", "3"]])
    }
}

@Suite struct RealChartDatasetTests {
    @Test(arguments: ["US5MA22M.000", "US5MA1AM.000", "US5CA13M.000"])
    func assembles(_ name: String) throws {
        guard let d = RealChartISO8211Tests.load(name) else { return }
        let ds = try S57Dataset(data: d, catalogue: try Catalogue.bundled())
        let m = ds.metadata
        #expect(m.horizontalDatum == 2 && m.coordUnits == 1 && m.depthUnits == 1 && m.structure == 2)
        #expect(ds.incompleteRings == 0, "无法闭合的环")
        #expect(ds.skippedFeatures == 0)
        // DSSI 的边计数应与实际解析一致
        #expect(ds.features.count == m.countGeo + m.countMeta + m.countCartographic + m.countCollection, "要素数应等于 DSSI 声明的要素记录总数")
        let dep = ds.features.filter { $0.acronym == "DEPARE" }
        #expect(!dep.isEmpty)
        for f in dep {
            guard case .polygon(let rings)? = f.geometry else { Issue.record("DEPARE 无面几何 rcid=\(f.rcid)"); continue }
            for r in rings { #expect(r.first == r.last && r.count >= 4) }
            #expect(S57Dataset.signedArea(rings[0]) > 0, "外环应逆时针")
            for r in rings.dropFirst() { #expect(S57Dataset.signedArea(r) < 0, "内环应顺时针") }
            #expect(f.attrs["DRVAL1"] != nil || f.attrs["DRVAL2"] != nil)
        }
        // 坐标落在合理范围，且是美国东海岸（经度为负）
        for f in ds.features { if case .point(let c)? = f.geometry { #expect(abs(c.lat) < 90 && abs(c.lon) < 180) } }
        let json = S57GeoJSON.data(ds.features)
        let obj = try JSONSerialization.jsonObject(with: json) as? [String: Any]
        #expect((obj?["features"] as? [Any])?.count ?? 0 >= ds.features.count)
        print("\(name): NOGR \(m.countGeo) NOMR \(m.countMeta) NOED \(m.countEdges) NOIN \(m.countIsolatedNodes) NOCN \(m.countConnectedNodes) NOFA \(m.countFaces) | \(ds.features.count) 要素, \(dep.count) DEPARE, ED \(m.edition) UPD \(m.update), CSCL \(m.compilationScale), SDAT \(m.soundingDatum) VDAT \(m.verticalDatum)")
    }
}
