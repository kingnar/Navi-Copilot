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

    /// 面的内部点（放面中心符号用）：在最大外环的包围盒中部取几条水平扫描线，求与所有环（含内环）的交点，
    /// 取其中最宽的「内部线段」的中点——凹形、带洞的面也保证落在面内。
    public static func interiorPoint(_ rings: [[Coord]]) -> Coord? {
        let outers = rings.filter { S57Dataset.signedArea($0) > 0 }
        guard let big = outers.max(by: { abs(S57Dataset.signedArea($0)) < abs(S57Dataset.signedArea($1)) }) ?? rings.first,
              let lo = big.map(\.lat).min(), let hi = big.map(\.lat).max(), hi > lo else { return nil }
        // 最大外环本身，加上落在它里面的内环
        let mine = rings.filter { r in
            if S57Dataset.signedArea(r) > 0 { return r == big }
            return r.first.map { contains(big, $0) } ?? false
        }
        var best: (w: Double, c: Coord)?
        for t in [0.5, 0.42, 0.58, 0.35, 0.65] {
            let y = lo + (hi - lo) * t
            var xs: [Double] = []
            for r in mine {
                var j = r.count - 1
                for i in r.indices {
                    let a = r[i], b = r[j]
                    if (a.lat > y) != (b.lat > y) { xs.append((b.lon - a.lon) * (y - a.lat) / (b.lat - a.lat) + a.lon) }
                    j = i
                }
            }
            xs.sort()
            var k = 0
            while k + 1 < xs.count {
                let w = xs[k + 1] - xs[k]
                if best == nil || w > best!.w { best = (w, Coord(lon: (xs[k] + xs[k + 1]) / 2, lat: y)) }
                k += 2
            }
        }
        return best?.c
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

    /// 线的中点（按长度取一半的位置，用平面经纬度近似；取最长的一条线）。
    public static func lineMidpoint(_ lines: [[Coord]]) -> Coord? {
        func len(_ l: [Coord]) -> Double { zip(l, l.dropFirst()).reduce(0) { $0 + hypot($1.1.lon - $1.0.lon, $1.1.lat - $1.0.lat) } }
        guard let l = lines.max(by: { len($0) < len($1) }), l.count >= 2 else { return lines.first?.first }
        let half = len(l) / 2
        var acc = 0.0
        for (a, b) in zip(l, l.dropFirst()) {
            let d = hypot(b.lon - a.lon, b.lat - a.lat)
            if acc + d >= half, d > 0 {
                let t = (half - acc) / d
                return Coord(lon: a.lon + (b.lon - a.lon) * t, lat: a.lat + (b.lat - a.lat) * t)
            }
            acc += d
        }
        return l[l.count / 2]
    }

    /// 水深点的整数部分与小数部分（小数部分供 SNDFRM04 缩小显示；无小数时为空串）。两者拼起来等于 `soundingLabel` 去掉小数点。
    public static func soundingParts(_ d: Double) -> (whole: String, frac: String) {
        let l = soundingLabel(d)
        guard let dot = l.firstIndex(of: ".") else { return (l, "") }
        return (String(l[..<dot]), String(l[l.index(after: dot)...]))
    }

    /// 水深点的附加标记（SNDFRM02）：`s` 扫测水深（TECSOU 含 6，画括线）、`q` 低可靠度（QUASOU ∈ {3,4,5,8,9}、STATUS 含 18 或 QUAPOS ∈ 2..9，画虚圈）、
    /// `u` 干出（负值，下划线代替负号）。取法来自 OpenCPN `SNDFRM02`（GPL-2+）。
    public static func soundingFlags(_ attrs: [String: S57Attr], depth d: Double) -> String {
        func ints(_ a: S57Attr?) -> [Int] { switch a { case .list(let l)?: return l; case .int(let i)?: return [i]; default: return [] } }
        var f = ""
        if ints(attrs["TECSOU"]).contains(6) { f += "s" }
        let q = ints(attrs["QUAPOS"])
        if !Set(ints(attrs["QUASOU"])).isDisjoint(with: [3, 4, 5, 8, 9]) || ints(attrs["STATUS"]).contains(18) || q.contains(where: { 2 <= $0 && $0 < 10 }) { f += "q" }
        if d < 0, Int((abs(d) * 10).rounded()) > 0 { f += "u" }
        return f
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
            let avl = props.removeValue(forKey: "avl") as? String   // 线 / 面的水深值：另输出一个点要素放文字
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
                for (c, d) in pts { var p = props; p["depth"] = d; p["label"] = soundingLabel(d); let sp = soundingParts(d); p["sw"] = sp.whole; p["sf"] = sp.frac
                    // 干出值用下划线而不是负号；有标记时图名带第 5 段
                    let fl = soundingFlags(f.attrs, depth: d), wn = sp.whole.hasPrefix("-") ? String(sp.whole.dropFirst()) : sp.whole
                    p["sa"] = "SND|A|\(wn)|\(sp.frac)|\(fl)"; p["sb"] = "SND|B|\(wn)|\(sp.frac)|\(fl)"; feats.append(["type": "Feature", "properties": p, "geometry": ["type": "Point", "coordinates": pos(c)]]) }
                continue
            case .lines(let rawLs):
                // QUALIN01：低精度边由 LOWACC21 替换，正常线只画其余部分（全是低精度时本要素不画正常线）
                let ls = (["COALNE", "SLCONS"].contains(f.acronym) ? f.normalLines : nil) ?? rawLs
                geom = ls.count == 1 ? ["type": "LineString", "coordinates": ls[0].map(pos)] : ["type": "MultiLineString", "coordinates": ls.map { $0.map(pos) }]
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
            if case .polygon = g { for k in ["lsP", "lsW", "lsC", "pLsP", "pLsW", "pLsC", "lc", "lbl", "tg", "tj", "tc"] { faceProps[k] = nil } }
            // 面中心符号：`asym` 是符号名，在面内部点另输出一个点要素（属性 `sym`），面本身不带
            faceProps["asym"] = nil; faceProps["asym2"] = nil; faceProps["asymRot"] = nil; faceProps["asym2Rot"] = nil
            feats.append(["type": "Feature", "properties": faceProps, "geometry": geom])
            faceProps["asym2"] = nil; faceProps["asym"] = nil; faceProps["asymRot"] = nil; faceProps["asym2Rot"] = nil
            // QUALIN01：定位质量低的边另画 LOWACC21 标记（叠在原线上；`lcW` ≈ 图高 4 pt）
            if !f.lowAccuracy.isEmpty, ["COALNE", "LNDARE", "SLCONS"].contains(f.acronym) {
                var p = props; p["lc"] = "LC|LOWACC21"; p["lcW"] = 4; p["_edge"] = 1
                for k in ["ac", "ap", "lsP", "lsW", "lsC", "pAc", "pLsP", "pLsW", "pLsC", "asym", "asym2", "lbl"] { p[k] = nil }
                feats.append(["type": "Feature", "properties": p, "geometry": ["type": "MultiLineString", "coordinates": f.lowAccuracy.map { $0.map(pos) }]])
            }
            // 线要素的中点符号：`asym`（符号名）+ 可选 `asymRot`（旋转角），在线中点另输出点要素
            if case .lines(let ls) = g, let c = lineMidpoint(ls) {
                for (key, rk) in [("asym", "asymRot"), ("asym2", "asym2Rot")] {
                    guard case let name as String = props[key] else { continue }
                    var p = props; p["sym"] = name
                    for k in ["asym", "asym2", "asymRot", "asym2Rot", "lsP", "lsW", "lsC", "pAc", "pLsP", "pLsW", "pLsC", "lc", "lcW", "lbl"] { p[k] = nil }
                    if let r = props[rk] { p["symRot"] = r }
                    feats.append(["type": "Feature", "properties": p, "geometry": ["type": "Point", "coordinates": pos(c)]])
                }
            }
            if case .polygon(let rings) = g, let c = interiorPoint(rings) {
                for (key, rk) in [("asym", "asymRot"), ("asym2", "asym2Rot")] {
                    guard case let name as String = props[key] else { continue }
                    var p = props; p["sym"] = name; p["asym"] = nil; p["asym2"] = nil; p["asymRot"] = nil; p["asym2Rot"] = nil
                    if let r = props[rk] { p["symRot"] = r }
                    for k in ["ac", "ap", "lsP", "lsW", "lsC", "pAc", "pLsP", "pLsW", "pLsC", "lc", "lcW", "lbl", "tg", "tj", "tc"] { p[k] = nil }
                    feats.append(["type": "Feature", "properties": p, "geometry": ["type": "Point", "coordinates": pos(c)]])
                }
                // 面上的文字（TE / TX，如海域名、锚地名）：在面内部点另输出一个文字点
                if props["lbl"] is String {
                    var p = props
                    for k in ["ac", "ap", "lsP", "lsW", "lsC", "pAc", "pLsP", "pLsW", "pLsC", "lc", "lcW", "asym", "asym2", "asymRot", "asym2Rot", "sym", "iso", "dv", "hostD1"] { p[k] = nil }
                    p["vo"] = 1; p["tk"] = 2   // 面文字放置优先级低于点要素名称（冲突时让位）
                    feats.append(["type": "Feature", "properties": p, "geometry": ["type": "Point", "coordinates": pos(c)]])
                }
            }
            if let avl {
                var c: Coord?
                if case .lines(let ls) = g { c = lineMidpoint(ls) } else if case .polygon(let rs) = g { c = interiorPoint(rs) }
                if let c {
                    var p = props; p["vlbl"] = avl; p["vo"] = 1
                    for k in ["ac", "ap", "lsP", "lsW", "lsC", "pAc", "pLsP", "pLsW", "pLsC", "lc", "lcW", "asym", "asym2", "asymRot", "asym2Rot", "lbl", "iso", "dv", "hostD1", "sym"] { p[k] = nil }
                    feats.append(["type": "Feature", "properties": p, "geometry": ["type": "Point", "coordinates": pos(c)]])
                }
            }
            // 贴着海岸的边（与 LNDARE 共边）对警戒区 / 限制区等区域符号线型不画：NOAA 同视口也不画，且码头一圈会被洋红线缠满。
            let dropShore: Set<String> = ["CTNARE", "PRCARE", "RESARE", "ACHARE", "CBLARE", "PIPARE", "MIPARE", "DMPGRD", "FAIRWY", "TSSLPT", "TSSBND", "TSEZNE", "ISTZNE", "SPLARE", "ICNARE", "OSPARE", "EXEZNE"]
            var bnd = f.boundary
            if dropShore.contains(f.acronym), f.boundaryOnShore.count == bnd.count {
                bnd = zip(bnd, f.boundaryOnShore).filter { !$0.1 }.map(\.0)
            }
            if f.acronym == "LNDARE", f.boundaryLow.count == bnd.count, bnd.count == f.boundary.count {
                bnd = zip(bnd, f.boundaryLow).filter { !$0.1 }.map(\.0)   // QUALIN01：低精度边由 LOWACC21 替换
            }
            if case .polygon = g, !bnd.isEmpty {
                var p = props; p["_edge"] = 1; p["lbl"] = nil; p["pAc"] = nil; p["ac"] = nil; p["ap"] = nil; p["asym"] = nil; p["asym2"] = nil; p["asymRot"] = nil; p["asym2Rot"] = nil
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
