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

    /// 水深点文字（S-52 SNDFRM04 的位数规则，SPEC §9）：先取到 0.1 m；< 31 m 且有小数时显示一位小数，整数不带小数点；
    /// ≥ 31 m 只显示整数部分——**截断而非四舍五入**（35.7 显示 35，不能偏深）。负值（干出高度）带负号。
    public static func soundingLabel(_ d: Double) -> String {
        let tenths = Int((abs(d) * 10).rounded())
        let sign = d < 0 && tenths > 0 ? "-" : ""
        let whole = tenths / 10, frac = tenths % 10
        if tenths < 310, frac > 0 { return "\(sign)\(whole).\(frac)" }
        return "\(sign)\(whole)"
    }

    public static func data(_ features: [S57Feature], depthEdges: [S57DepthEdge] = [], include: (S57Feature) -> Bool = { _ in true }, extra: (S57Feature) -> [String: Any] = { _ in [:] }) -> Data {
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
                for (c, d) in pts { var p = props; p["depth"] = d; p["label"] = soundingLabel(d); feats.append(["type": "Feature", "properties": p, "geometry": ["type": "Point", "coordinates": pos(c)]]) }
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
            // 面要素：填充色 `ac` 留在面上，边界线型 `lsP/lsW/lsC` 只放在 `_edge` 线要素上（否则线图层会连被屏蔽的边一起描）
            var faceProps = props
            if case .polygon = g { for k in ["lsP", "lsW", "lsC", "lc"] { faceProps[k] = nil } }
            feats.append(["type": "Feature", "properties": faceProps, "geometry": geom])
            // 贴着海岸的边（与 LNDARE 共边）对警戒区 / 限制区等区域符号线型不画：NOAA 同视口也不画，且码头一圈会被洋红线缠满。
            let dropShore: Set<String> = ["CTNARE", "PRCARE", "RESARE", "ACHARE", "CBLARE", "PIPARE", "MIPARE", "DMPGRD", "FAIRWY", "TSSLPT", "TSSBND", "TSEZNE", "ISTZNE", "SPLARE", "ICNARE", "OSPARE", "EXEZNE"]
            var bnd = f.boundary
            if dropShore.contains(f.acronym), f.boundaryOnShore.count == bnd.count {
                bnd = zip(bnd, f.boundaryOnShore).filter { !$0.1 }.map(\.0)
            }
            if case .polygon = g, !bnd.isEmpty {
                var p = props; p["_edge"] = 1; p["ac"] = nil; p["ap"] = nil
                feats.append(["type": "Feature", "properties": p, "geometry": ["type": "MultiLineString", "coordinates": bnd.map { $0.map(pos) }]])
            }
        }
        // 深度面的边：带两侧深度，供 App 按安全等深线动态过滤（class "_SE" 不是 S-57 物标，拾取时跳过）
        for e in depthEdges where e.coords.count >= 2 {
            var p: [String: Any] = ["class": "_SE", "dA": e.dA, "land": e.land ? 1 : 0, "zb": 0]
            if let b = e.dB { p["dB"] = b }
            if let v = e.valdco { p["vc"] = v }
            feats.append(["type": "Feature", "properties": p, "geometry": ["type": "LineString", "coordinates": e.coords.map(pos)]])
        }
        let empty = Data("{\"type\":\"FeatureCollection\",\"features\":[]}".utf8)
        let root: [String: Any] = ["type": "FeatureCollection", "features": feats]
        // 含 nan / inf 时 JSONSerialization 会抛 ObjC 异常，Swift 的 try? 接不住会直接崩溃：序列化前必须校验（审核 N-05）
        guard JSONSerialization.isValidJSONObject(root) else { return empty }
        return (try? JSONSerialization.data(withJSONObject: root)) ?? empty
    }
}
