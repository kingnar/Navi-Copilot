import Foundation

public enum S57GeoJSON {
    /// 输出 RFC 7946 FeatureCollection。`include` 过滤要素；面要素若有可见边界，另输出一条 `_edge: true` 的线要素供描边。
    /// 射线法：点是否在环内。
    static func contains(_ ring: [Coord], _ p: Coord) -> Bool {
        var inside = false, j = ring.count - 1
        for i in ring.indices {
            let a = ring[i], b = ring[j]
            if (a.lat > p.lat) != (b.lat > p.lat), p.lon < (b.lon - a.lon) * (p.lat - a.lat) / (b.lat - a.lat) + a.lon { inside.toggle() }
            j = i
        }
        return inside
    }

    public static func data(_ features: [S57Feature], include: (S57Feature) -> Bool = { _ in true }, extra: (S57Feature) -> [String: Any] = { _ in [:] }) -> Data {
        var feats: [[String: Any]] = []
        func pos(_ c: Coord) -> [Double] { [c.lon, c.lat] }
        for f in features where include(f) {
            guard let g = f.geometry else { continue }
            var props: [String: Any] = ["class": f.acronym, "objl": f.objl, "rcid": f.rcid]
            for (k, v) in extra(f) { props[k] = v }
            for (k, v) in f.attrs {
                switch v { case .int(let i): props[k] = i; case .double(let d): if d.isFinite { props[k] = d }; case .string(let s): props[k] = s; case .list(let l): props[k] = l }
            }
            if f.acronym == "LIGHTS", let lbl = S57Portrayal.lightLabel(attrs: f.attrs) {
                props["lightLabel"] = lbl
            }
            if (f.acronym == "BRIDGE" || f.acronym == "CBLOHD"), case .double(let vc)? = f.attrs["VERCLR"] {
                props["clrLabel"] = String(format: "净空 %.1fm", vc)
            }
            if f.acronym == "BERTHS", case .string(let bn)? = f.attrs["OBJNAM"], !bn.isEmpty {
                props["berthLabel"] = bn
            }
            let geom: [String: Any]
            switch g {
            case .point(let c): geom = ["type": "Point", "coordinates": pos(c)]
            case .soundings(let pts):
                // 每个水深点单独成要素，水深放进 `depth` 属性（MapLibre 不读第三维）
                for (c, d) in pts { var p = props; p["depth"] = d; p["label"] = d.magnitude < 31 ? String(format: "%.1f", d) : String(format: "%.0f", d); feats.append(["type": "Feature", "properties": p, "geometry": ["type": "Point", "coordinates": pos(c)]]) }
                continue
            case .lines(let ls): geom = ls.count == 1 ? ["type": "LineString", "coordinates": ls[0].map(pos)] : ["type": "MultiLineString", "coordinates": ls.map { $0.map(pos) }]
            case .polygon(let rings):
                // 多个外环（逆时针）拆成 MultiPolygon，内环归入前一个外环
                var polys: [[[[Double]]]] = []
                var outers: [[Coord]] = []
                for r in rings {
                    if S57Dataset.signedArea(r) > 0 || polys.isEmpty { polys.append([r.map(pos)]); outers.append(r) }
                    else {
                        // 内环归入「包含它的」外环，找不到再退回最后一个（审 P13）
                        let host = r.first.flatMap { p in outers.lastIndex { contains($0, p) } } ?? (polys.count - 1)
                        polys[host].append(r.map(pos))
                    }
                }
                geom = polys.count == 1 ? ["type": "Polygon", "coordinates": polys[0]] : ["type": "MultiPolygon", "coordinates": polys]
            }
            feats.append(["type": "Feature", "properties": props, "geometry": geom])
            if case .polygon = g, !f.boundary.isEmpty {
                var p = props; p["_edge"] = 1
                feats.append(["type": "Feature", "properties": p, "geometry": ["type": "MultiLineString", "coordinates": f.boundary.map { $0.map(pos) }]])
            }
        }
        let empty = Data("{\"type\":\"FeatureCollection\",\"features\":[]}".utf8)
        let root: [String: Any] = ["type": "FeatureCollection", "features": feats]
        // 含 nan / inf 时 JSONSerialization 会抛 ObjC 异常，Swift 的 try? 接不住会直接崩溃：序列化前必须校验（审核 N-05）
        guard JSONSerialization.isValidJSONObject(root) else { return empty }
        return (try? JSONSerialization.data(withJSONObject: root)) ?? empty
    }
}
