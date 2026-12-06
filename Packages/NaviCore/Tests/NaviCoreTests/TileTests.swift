import Testing
import Foundation
@testable import NaviCore

private func spec(_ t: String) -> TileSourceSpec { TileSourceSpec(id: "t", name: "t", urlTemplate: t) }

@Suite struct TileTemplateTests {
    @Test func plainXYZPassesThrough() throws {
        let r = try TileTemplate.resolve(spec("https://tile.example.com/{z}/{x}/{y}.png"))
        #expect(r.urls == ["https://tile.example.com/{z}/{x}/{y}.png"] && !r.tms)
    }

    @Test func tmsSubdomainQuadkeyBboxKey() throws {
        let tms = try TileTemplate.resolve(spec("https://t.example.com/{z}/{x}/{-y}.png"))
        #expect(tms.tms && tms.urls == ["https://t.example.com/{z}/{x}/{y}.png"])
        let sub = try TileTemplate.resolve(spec("https://{s}.example.com/{z}/{x}/{y}.png"), subdomains: ["t0", "t1"])
        #expect(sub.urls == ["https://t0.example.com/{z}/{x}/{y}.png", "https://t1.example.com/{z}/{x}/{y}.png"])
        let q = try TileTemplate.resolve(spec("https://e.example.com/{q}.jpg"))
        #expect(q.urls == ["https://e.example.com/{quadkey}.jpg"])
        let b = try TileTemplate.resolve(spec("https://w.example.com/wms?bbox={bbox}&w=256"))
        #expect(b.urls[0].contains("{bbox-epsg-3857}"))
        let k = try TileTemplate.resolve(spec("https://api.example.com/{z}/{x}/{y}.png?key={key}"), key: "SECRET")
        #expect(k.urls == ["https://api.example.com/{z}/{x}/{y}.png?key=SECRET"])
    }

    @Test func rejectsBadInput() {
        func err(_ t: String, key: String? = nil) -> TileSourceError? {
            do { _ = try TileTemplate.resolve(spec(t), key: key); return nil } catch { return error as? TileSourceError }
        }
        #expect(err("") == .empty)
        #expect(err("https://x.com/{z}/{x}/{y}/{foo}") == .unknownPlaceholder("foo"))
        #expect(err("https://x.com/tile.png") == .missingCoordinates)
        #expect(err("https://x.com/{z}/{x}/{y}?k={key}") == .missingKey)
        #expect(err("ftp://x.com/{z}/{x}/{y}") == .invalidURL)
        #expect(err("https://x.com/{z") == .invalidURL)
    }

    @Test func httpOnlyForLocalHosts() {
        func ok(_ t: String) -> Bool { (try? TileTemplate.resolve(spec(t))) != nil }
        #expect(!ok("http://tile.example.com/{z}/{x}/{y}.png"))
        #expect(ok("http://192.168.1.20:8080/{z}/{x}/{y}.png"))
        #expect(ok("http://10.0.0.5/{z}/{x}/{y}.png"))
        #expect(ok("http://172.20.1.1/{z}/{x}/{y}.png"))
        #expect(!ok("http://172.32.1.1/{z}/{x}/{y}.png"))       // 不在 172.16/12
        #expect(!ok("http://8.8.8.8/{z}/{x}/{y}.png"))
        #expect(ok("http://localhost:8000/{z}/{x}/{y}.png"))
        #expect(ok("http://tiles.local/{z}/{x}/{y}.png"))
    }

    @Test func gcjDomainsForbidden() {
        for u in ["https://webrd01.is.autonavi.com/appmaptile?x={x}&y={y}&z={z}", "https://wprd01.amap.com/{z}/{x}/{y}",
                  "https://rt0.map.gtimg.com/tile?z={z}&x={x}&y={y}", "https://shangetu1.map.bdimg.com/it/u=x={x};y={y};z={z}"] {
            #expect(throws: TileSourceError.self) { try TileTemplate.resolve(spec(u)) }
        }
        #expect((try? TileTemplate.resolve(spec("https://notbaidu.com.example.org/{z}/{x}/{y}"))) != nil) // 后缀匹配须按点分界
    }
}

@Suite struct MercatorTests {
    @Test func knownValuesAgainstIndependentCalc() {
        // 独立 Python 计算：45°N 处 3857 = 5621521.486，3395 = 5591295.919
        #expect(abs(Mercator.y3857(latDeg: 45) - 5_621_521.486) < 0.01)
        #expect(abs(Mercator.y3395(latDeg: 45) - 5_591_295.919) < 0.01)
        #expect(abs(Mercator.y3395(latDeg: 0)) < 1e-6)
    }

    @Test func inverseRoundTrips() {
        for lat in [-60.0, -10, 0, 12.5, 31.2, 45, 70] {
            #expect(abs(Mercator.lat(fromY3395: Mercator.y3395(latDeg: lat)) - lat) < 1e-9)
            #expect(abs(Mercator.lat(fromY3857: Mercator.y3857(latDeg: lat)) - lat) < 1e-9)
        }
    }

    @Test func misreadOffsetMatchesCaptMateWarning() {
        // 31°N 偏南约 10.17 nm（独立计算），与竞品提示的 10–11 nm 一致
        let off = Mercator.misreadOffsetNM(latDeg: 31)
        #expect(abs(off - 10.17) < 0.05, "off=\(off)")
    }
}

@Suite struct TileMathAndCatalogTests {
    @Test func tileXYAndQuadkeyKnownValues() {
        // 公开惯例值：z=3 的 (x=3,y=5) 对应四叉键 "213"（微软 Bing 文档示例）
        #expect(TileMath.quadkey(.init(z: 3, x: 3, y: 5)) == "213")
        let t = TileMath.tile(latDeg: 0.0001, lonDeg: -179.9999, z: 1)
        #expect(t == .init(z: 1, x: 0, y: 0))
        let sh = TileMath.tile(latDeg: 31.2, lonDeg: 121.5, z: 10)
        #expect(sh.x == 857 && sh.y == 418, "x=\(sh.x) y=\(sh.y)")
    }

    @Test func bboxOfWorldTileAndFill() {
        let b = TileMath.bbox3857(.init(z: 0, x: 0, y: 0))
        #expect(abs(b.0 + 20_037_508.342789244) < 1e-6 && abs(b.3 - 20_037_508.342789244) < 1e-6)
        let u = TileMath.fill("https://x/{z}/{x}/{y}?q={quadkey}&b={bbox-epsg-3857}", .init(z: 1, x: 1, y: 0), tms: true)
        #expect(u.hasPrefix("https://x/1/1/1?q=1&b=0.000000,"), "\(u)")
    }

    @Test func everyCatalogEntryResolves() throws {
        for e in TileCatalog.all {
            let r = try TileTemplate.resolve(e.spec, key: "K", subdomains: TileCatalog.subdomains(for: e.id))
            #expect(!r.urls.isEmpty)
            if !e.termsVerified { #expect(e.note.contains("待核实")) }       // 未核实的必须明示
            if e.group == .builtin && !e.termsVerified { #expect(!e.offlineAllowed) }
        }
        #expect(Set(TileCatalog.all.map(\.id)).count == TileCatalog.all.count)
    }
}
