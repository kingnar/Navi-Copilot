import Testing
import Foundation
import SQLite3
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

@Suite struct ReprojectTests {
    typealias T = TileMath.XYZ

    @Test("3395 相对 3857 在北纬 45° 处向北偏移约 30.2 km（EPSG 公开参考值 5621521.49 − 5591295.92 m）")
    func shiftAt45() throws {
        let t = TileMath.tile(latDeg: 45, lonDeg: 10, z: 8)
        let web = Reproject.sourceAxes(target: t, size: 256, projection: .webMercator).v
        let m95 = Reproject.sourceAxes(target: t, size: 256, projection: .mercator3395).v
        // 找到纬度最接近 45° 的行
        let (_, _, _, maxY) = TileMath.bbox3857(t)
        let step = 2 * Double.pi * Mercator.a / Double(1 << 8) / 256
        let j = (0..<256).min { abs(Mercator.lat(fromY3857: maxY - (Double($0) + 0.5) * step) - 45) < abs(Mercator.lat(fromY3857: maxY - (Double($1) + 0.5) * step) - 45) }!
        let expectedPx = (5_621_521.49 - 5_591_295.92) / (2 * Double.pi * Mercator.a) * Double(256 << 8)
        #expect(abs((m95[j] - web[j]) - expectedPx) < 1.0, "实际 \(m95[j] - web[j])，期望 \(expectedPx)")
    }

    @Test("赤道附近 3395 与 3857 几乎不偏移；列方向恒等")
    func equatorIdentity() {
        let t = T(z: 6, x: 32, y: 31)     // 底边紧贴赤道北侧
        let a = Reproject.sourceAxes(target: t, size: 256, projection: .mercator3395)
        let w = Reproject.sourceAxes(target: t, size: 256, projection: .webMercator)
        #expect(a.u == w.u)
        #expect(abs(a.v[255] - w.v[255]) < 0.01)
    }

    @Test("3395：赤道北侧像素取自同索引源瓦片；所需源瓦片数合理")
    func render3395PicksTile() {
        let t = T(z: 2, x: 1, y: 1)
        let tiles = Reproject.sourceTiles(target: t, size: 256, projection: .mercator3395)
        #expect(tiles.contains(t) && tiles.count <= 4)
        let out = Reproject.render(target: t, size: 256, projection: .mercator3395) { s in
            var b = [UInt8](repeating: 0, count: 256 * 256 * 4)
            for k in 0..<(256 * 256) { b[k * 4] = UInt8(s.x * 40 + 10); b[k * 4 + 1] = UInt8(s.y * 40 + 10); b[k * 4 + 3] = 255 }
            return b
        }
        let o = (255 * 256 + 128) * 4
        #expect(out[o] == 50 && out[o + 1] == 50 && out[o + 3] == 255)      // 源 (1,1)
    }

    @Test("4326：z1 西北象限中部像素取自源 (1,0)；缺失源瓦片输出透明")
    func render4326() {
        let t = T(z: 1, x: 0, y: 0)
        let out = Reproject.render(target: t, size: 256, projection: .geographic4326) { s in
            guard s == T(z: 1, x: 1, y: 0) else { return nil }
            var b = [UInt8](repeating: 0, count: 256 * 256 * 4)
            for k in 0..<(256 * 256) { b[k * 4] = 200; b[k * 4 + 3] = 255 }
            return b
        }
        let mid = (128 * 256 + 128) * 4
        #expect(out[mid] == 200 && out[mid + 3] == 255)
        let left = (128 * 256 + 10) * 4                      // 经度约 −174°，源 (0,0) 缺失
        #expect(out[left + 3] == 0)
    }
}

@Suite struct MBTilesTests {
    static func makeDB(format: String = "png", withTiles: Bool = true) throws -> String {
        let path = NSTemporaryDirectory() + "t-\(UUID().uuidString).mbtiles"
        var db: OpaquePointer?
        #expect(sqlite3_open(path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        var sql = "CREATE TABLE metadata (name TEXT, value TEXT); INSERT INTO metadata VALUES ('name','测试港区'),('format','\(format)'),('minzoom','3'),('maxzoom','12'),('attribution','自测');"
        if withTiles {
            // XYZ (z=3,x=5,y=2) → TMS 行 = 7−2 = 5
            sql += "CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB);"
            sql += "INSERT INTO tiles VALUES (3,5,5,x'89504E470D0A1A0A');"
        }
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        return path
    }

    @Test("读取元数据与瓦片，XYZ→TMS 行号换算正确")
    func readsTiles() throws {
        let m = try MBTiles(path: try Self.makeDB())
        #expect(m.name == "测试港区" && m.minZoom == 3 && m.maxZoom == 12 && m.attribution == "自测")
        let d = try #require(m.tile(z: 3, x: 5, y: 2))
        #expect(MBTiles.mimeType(of: d) == "image/png")
        #expect(m.tile(z: 3, x: 5, y: 5) == nil)        // 错行号取不到
        #expect(m.tile(z: 3, x: 99, y: 2) == nil)       // 越界
    }

    @Test("缺 tiles 表与矢量格式被拒绝")
    func rejects() throws {
        #expect(throws: MBTilesError.notMBTiles) { try MBTiles(path: try Self.makeDB(withTiles: false)) }
        #expect(throws: MBTilesError.vectorNotSupported) { try MBTiles(path: try Self.makeDB(format: "pbf")) }
        #expect(throws: MBTilesError.self) { try MBTiles(path: "/nonexistent/x.mbtiles") }
    }
}

@Suite struct ArcGISServiceTests {
    static func json(wkid: Int, ox: Double, oy: Double, res0: Double, levels: [Int] = [0, 1, 2], cached: Bool = true) -> Data {
        let lods = levels.map { "{\"level\":\($0),\"resolution\":\(res0 / pow(2, Double($0))),\"scale\":1}" }.joined(separator: ",")
        return Data("""
        {"mapName":"Ocean","singleFusedMapCache":\(cached),"tileInfo":{"rows":256,"cols":256,"origin":{"x":\(ox),"y":\(oy)},
        "spatialReference":{"wkid":\(wkid)},"lods":[\(lods)]}}
        """.utf8)
    }
    let w = 20037508.342789244

    @Test("3857 标准方案 → z/y/x 模板")
    func webMercator() throws {
        let s = try ArcGISService.parse(baseURL: "https://x.example/arcgis/rest/services/Ocean/MapServer/?f=json",
                                        json: Self.json(wkid: 102100, ox: -w, oy: w, res0: 156543.03392800014))
        #expect(s.projection == .webMercator && s.maxZoom == 2 && s.minZoom == 0)
        #expect(s.urlTemplate == "https://x.example/arcgis/rest/services/Ocean/MapServer/tile/{z}/{y}/{x}")
    }

    @Test("4326 与 3395 识别；非标准原点、跳级 LOD、动态服务、未知坐标系被拒")
    func variantsAndRejects() throws {
        #expect(try ArcGISService.parse(baseURL: "https://x.example/MapServer", json: Self.json(wkid: 4326, ox: -180, oy: 90, res0: 0.703125)).projection == .geographic4326)
        #expect(try ArcGISService.parse(baseURL: "https://x.example/MapServer", json: Self.json(wkid: 3395, ox: -w, oy: w, res0: 156543.03392800014)).projection == .mercator3395)
        #expect(throws: ArcGISError.unsupportedOrigin) { try ArcGISService.parse(baseURL: "https://x.example/M", json: Self.json(wkid: 4326, ox: -400, oy: 400, res0: 0.703125)) }
        #expect(throws: ArcGISError.levelMismatch) { try ArcGISService.parse(baseURL: "https://x.example/M", json: Self.json(wkid: 4326, ox: -180, oy: 90, res0: 0.3515625, levels: [0, 1])) }
        #expect(throws: ArcGISError.notCached) { try ArcGISService.parse(baseURL: "https://x.example/M", json: Self.json(wkid: 4326, ox: -180, oy: 90, res0: 0.703125, cached: false)) }
        #expect(throws: ArcGISError.unsupportedSpatialReference(2154)) { try ArcGISService.parse(baseURL: "https://x.example/M", json: Self.json(wkid: 2154, ox: 0, oy: 0, res0: 1)) }
        #expect(throws: ArcGISError.notJSON) { try ArcGISService.parse(baseURL: "https://x.example/M", json: Data("<html>".utf8)) }
    }
}

@Suite struct WMSTests {
    @Test("1.3.0 用 CRS，1.1.1 用 SRS；保留服务器自有参数并去重固定参数")
    func builds() throws {
        let t = try WMSBuilder.template(base: "https://w.example/wms?map=a.map&REQUEST=GetCapabilities&service=WMS", layers: "depth, wrecks")
        #expect(t.contains("map=a.map") && t.contains("LAYERS=depth,wrecks") && t.contains("CRS=EPSG:3857") && t.hasSuffix("&BBOX={bbox}"))
        #expect(!t.contains("GetCapabilities") && !t.contains("SRS=EPSG"))
        let u = try WMSBuilder.template(base: "https://w.example/wms", layers: "x", version: "1.1.1")
        #expect(u.contains("SRS=EPSG:3857") && !u.contains("CRS="))
        #expect(throws: WMSError.noLayers) { try WMSBuilder.template(base: "https://w.example/wms", layers: " , ") }
        #expect(throws: WMSError.invalidBase) { try WMSBuilder.template(base: "not a url", layers: "x") }
    }

    @Test("生成的模板能通过 URL 守卫")
    func passesGuard() throws {
        let t = try WMSBuilder.template(base: "https://w.example/wms", layers: "x")
        let r = try TileTemplate.resolve(TileSourceSpec(id: "w", name: "w", urlTemplate: t))
        #expect(r.urls[0].contains("{bbox-epsg-3857}"))
    }
}
