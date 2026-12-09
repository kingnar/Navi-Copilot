import Foundation

/// 一条被深度面使用的边：`dA` 为相邻深度面 DRVAL1 的最小值，`dB` 为最大值（仅一个深度面时为 nil）；
/// `land` 表示该边同时被陆地 / 未测区面使用；`valdco` 为共享该边的等深线要素的 VALDCO。
public struct S57DepthEdge: Sendable, Equatable {
    public var coords: [Coord]
    public var dA: Double
    public var dB: Double?
    public var land: Bool
    public var valdco: Double?

    /// 该边是否应画成安全等深线（DEPARE03 逻辑，SPEC §9）：
    /// ① 共享的等深线 VALDCO 恰等于安全等深线；② 两侧深度面一侧浅于、另一侧不浅于安全等深线；
    /// ③ 与陆地 / 未测区相接，且深度面本身不浅于安全等深线（沿岸安全水域一侧）。
    public func isSafetyContour(_ sc: Double) -> Bool {
        if let v = valdco, v == sc { return true }
        if let b = dB, dA < sc, b >= sc { return true }
        if land, dA >= sc { return true }
        return false
    }
}

public enum S57Error: Error, Equatable {
    case catalogueMissing, notBaseCell, missingMetadata
    case unsupportedDatum(String), unsupportedTopology(Int), tooManyRecords
}

public struct Coord: Sendable, Equatable {
    public var lon: Double
    public var lat: Double
    public init(lon: Double, lat: Double) { self.lon = lon; self.lat = lat }
}

public enum S57Geometry: Sendable, Equatable {
    case point(Coord)
    /// 水深点（SOUNDG）：每点带水深（m，已除 SOMF）。
    case soundings([(Coord, Double)])
    case lines([[Coord]])
    /// 外环在前、内环在后；外环逆时针、内环顺时针（RFC 7946）。
    case polygon([[Coord]])

    public static func == (a: S57Geometry, b: S57Geometry) -> Bool {
        switch (a, b) {
        case (.point(let x), .point(let y)): return x == y
        case (.lines(let x), .lines(let y)): return x == y
        case (.polygon(let x), .polygon(let y)): return x == y
        case (.soundings(let x), .soundings(let y)): return x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }
}

public enum S57Attr: Sendable, Equatable { case int(Int), double(Double), string(String), list([Int]) }

public struct S57Feature: Sendable {
    public var rcid: Int
    public var objl: Int
    public var acronym: String
    public var prim: Int
    public var geometry: S57Geometry?
    /// 面要素的可见边界（剔除 MASK=1 与 USAG=3 的边）。
    public var boundary: [[Coord]] = []
    /// 与 `boundary` 一一对应：该边同时是陆地（LNDARE）的边，即贴着海岸线。
    public var boundaryOnShore: [Bool] = []
    var boundaryKeys: [UInt64] = []
    /// 定位质量低的边（边上的 QUAPOS 为 2…9，QUALIN01）的坐标；供另画 LOWACC21 标记。
    public var lowAccuracy: [[Coord]] = []
    /// 线要素去掉低精度边后的几何（QUALIN01：低精度边改用 LOWACC21 线型替换，而不是叠加）；无低精度边时为 nil。
    public var normalLines: [[Coord]]? = nil
    /// 与 `boundary` 一一对应：该边是否低精度。
    public var boundaryLow: [Bool] = []
    public var attrs: [String: S57Attr]
}

public struct S57Metadata: Sendable, Equatable {
    public var name = "", edition = "", update = "", issueDate = ""
    public var intendedUsage = 0
    public var horizontalDatum = 0, verticalDatum = 0, soundingDatum = 0
    public var compilationScale = 0
    public var depthUnits = 0, coordUnits = 0
    public var coordMultiplier = 10_000_000.0, soundingMultiplier = 10.0
    public var attrLevel = 0, natLevel = 0, structure = 0
    // DSSI 的记录计数（用于核对解析是否完整）
    public var countMeta = 0, countCartographic = 0, countGeo = 0, countCollection = 0
    public var countIsolatedNodes = 0, countConnectedNodes = 0, countEdges = 0, countFaces = 0
}

/// 一个 S-57 基础图幅（.000）。解析为要素列表；更新文件（.001+）v1 不应用，调用方须据 `metadata.update` 提示「未更新」。
public struct S57Dataset: Sendable {
    public let metadata: S57Metadata
    public let features: [S57Feature]
    /// 无法闭合的面环数（应为 0；非 0 说明数据缺边或拓扑异常）。
    public let incompleteRings: Int
    public let skippedFeatures: Int
    /// 深度面（DEPARE / DRGARE）的边及其两侧深度，用于按船员安全等深线动态判定「安全等深线」（S-52 DEPARE 条件符号逻辑，见 SPEC §9）。
    public let depthEdges: [S57DepthEdge]

    public static let maxRecords = 1_000_000
    /// 全图幅展开坐标总预算：防重复指针把 ~200 KB 文件放大成上亿坐标（审核 N-06）。真实 ENC 远低于此。
    public static let maxExpandedCoordinates = 12_000_000

    public init(data: Data, catalogue: Catalogue) throws {
        try self.init(cell: try S57Cell(data: data), catalogue: catalogue)
    }

    /// 基础图幅 + 按序号连续的更新文件（`.001`、`.002`…）。任一更新不合法即整体抛错。
    public init(base: Data, updates: [Data], catalogue: Catalogue) throws {
        var cell = try S57Cell(data: base)
        for u in updates { try cell.apply(update: u) }
        try self.init(cell: cell, catalogue: catalogue)
    }

    /// 阶段 2：从记录层组装几何与属性。
    public init(cell: S57Cell, catalogue: Catalogue) throws {
        let meta = cell.metadata
        // 拒绝清单（SPEC / 审 P10）：非 WGS-84、非经纬度、非米、非链节点拓扑
        guard meta.horizontalDatum == 2 else { throw S57Error.unsupportedDatum("HDAT=\(meta.horizontalDatum)（需 2=WGS 84）") }
        guard meta.coordUnits == 1 else { throw S57Error.unsupportedDatum("COUN=\(meta.coordUnits)（需 1=经纬度）") }
        guard meta.depthUnits == 1 else { throw S57Error.unsupportedDatum("DUNI=\(meta.depthUnits)（需 1=米）") }
        guard meta.structure == 2 else { throw S57Error.unsupportedTopology(meta.structure) }
        self.metadata = meta

        var nodes: [UInt64: Node] = [:], edges: [UInt64: Edge] = [:]
        for (key, r) in cell.spatial {
            if r.rcnm == 110 || r.rcnm == 120 {
                nodes[key] = Node(xy: r.sg2d, xyz: r.sg3d, attv: r.attv)
            } else if r.rcnm == 130 {
                var begin: UInt64?, end: UInt64?
                for p in r.vrpt {
                    if p.topi == 1 { begin = p.key } else if p.topi == 2 { end = p.key }
                }
                var quapos: Int?
                if let a = r.attv.last(where: { catalogue.attributes[$0.code]?.acronym == "QUAPOS" }),
                   let def = catalogue.attributes[a.code], case .int(let v)? = Self.attr(a.raw, def.type, level: meta.attrLevel) { quapos = v }
                edges[key] = Edge(begin: begin, end: end, xy: r.sg2d, quapos: quapos)
            }
        }

        let comf = meta.coordMultiplier, somf = meta.soundingMultiplier
        func validCoord(lon: Double, lat: Double) -> Coord? {
            guard lon.isFinite, lat.isFinite, (-180...180).contains(lon), (-90...90).contains(lat) else { return nil }
            return Coord(lon: lon, lat: lat)
        }
        func coord(_ p: (Int, Int)) -> Coord? {
            validCoord(lon: Double(p.0) / comf, lat: Double(p.1) / comf)
        }

        func edgeCoords(_ e: Edge) -> [Coord]? {
            guard let b = e.begin, let en = e.end, let nb = nodes[b]?.xy.first, let ne = nodes[en]?.xy.first,
                  let cb = coord(nb), let ce = coord(ne) else { return nil }
            var mids: [Coord] = []
            mids.reserveCapacity(e.xy.count)
            for p in e.xy {
                guard let c = coord(p) else { return nil }
                mids.append(c)
            }
            return [cb] + mids + [ce]
        }

        var out: [S57Feature] = []
        struct EdgeUse { var depths: [Int: Double] = [:]; var land = false; var valdco: Double? }
        var edgeUse: [UInt64: EdgeUse] = [:]
        func number(_ a: S57Attr?) -> Double? {
            switch a { case .double(let d)?: return d; case .int(let i)?: return Double(i); default: return nil }
        }
        var incomplete = 0, skipped = cell.skippedRecords
        var coordBudget = Self.maxExpandedCoordinates
        out.reserveCapacity(cell.features.count)
        for rec in cell.features {
            let objl = rec.objl, rcid = rec.rcid, prim = rec.prim
            let acr = catalogue.objects[objl]?.acronym ?? "OBJL\(objl)"
            var attrs: [String: S57Attr] = [:]
            for (rows, lvl) in [(rec.attf, meta.attrLevel), (rec.natf, meta.natLevel)] {
                for r in rows {
                    guard let def = catalogue.attributes[r.code] else { continue }
                    if let v = Self.attr(r.raw, def.type, level: lvl) { attrs[def.acronym] = v }
                }
            }
            let ptrs = rec.fspt
            // 展开前先估算该要素将产生的坐标数（面要素环 + 可见边界各一份），超预算整体丢弃
            let cost: Int = {
                switch prim {
                case 1: return ptrs.reduce(0) { $0 + (nodes[$1.key].map { max($0.xy.count, $0.xyz.count) } ?? 0) }
                case 2: return ptrs.reduce(0) { $0 + (edges[$1.key].map { $0.xy.count + 2 } ?? 0) }
                case 3: return 2 * ptrs.reduce(0) { $0 + (edges[$1.key].map { $0.xy.count + 2 } ?? 0) }
                default: return 0
                }
            }()
            guard cost <= coordBudget else { skipped += 1; continue }
            coordBudget -= cost
            var f = S57Feature(rcid: rcid, objl: objl, acronym: acr, prim: prim, geometry: nil, attrs: attrs)
            // 点要素的定位质量 QUAPOS 在其节点（空间记录）上，要素记录本身没有；已有则不覆盖
            if prim == 1, attrs["QUAPOS"] == nil, let n = ptrs.first.flatMap({ nodes[$0.key] }),
               let r = n.attv.last(where: { catalogue.attributes[$0.code]?.acronym == "QUAPOS" }),
               let def = catalogue.attributes[r.code], let v = Self.attr(r.raw, def.type, level: meta.attrLevel) {
                f.attrs["QUAPOS"] = v
            }
            switch prim {
            case 1:
                // SOUNDG 可有多个指针 / 多个节点：全部收集（审 P13）
                let sounds = ptrs.compactMap { nodes[$0.key] }.flatMap { $0.xyz }
                let validSounds = sounds.compactMap { pt -> (Coord, Double)? in
                    guard let c = validCoord(lon: Double(pt.0) / comf, lat: Double(pt.1) / comf) else { return nil }
                    let d = Double(pt.2) / somf
                    guard d.isFinite else { return nil }
                    return (c, d)
                }
                if !validSounds.isEmpty { f.geometry = .soundings(validSounds) }
                else if let p = ptrs.first, let n = nodes[p.key], let c = n.xy.first, let vc = coord(c) { f.geometry = .point(vc) }
            case 2:
                var parts: [[Coord]] = []
                var cur: [Coord] = []
                var nParts: [[Coord]] = [], nCur: [Coord] = []
                for p in ptrs {
                    guard let e = edges[p.key], var cs = edgeCoords(e) else { continue }
                    let low = e.quapos.map { (2..<10).contains($0) } ?? false
                    if low { f.lowAccuracy.append(cs) }
                    if p.ornt == 2 { cs.reverse() }
                    if let last = cur.last, last == cs.first { cur += cs.dropFirst() }
                    else { if !cur.isEmpty { parts.append(cur) }; cur = cs }
                    if low { if !nCur.isEmpty { nParts.append(nCur); nCur = [] } }
                    else if let last = nCur.last, last == cs.first { nCur += cs.dropFirst() }
                    else { if !nCur.isEmpty { nParts.append(nCur) }; nCur = cs }
                }
                if !cur.isEmpty { parts.append(cur) }
                if !nCur.isEmpty { nParts.append(nCur) }
                if !parts.isEmpty { f.geometry = .lines(parts) }
                if !f.lowAccuracy.isEmpty { f.normalLines = nParts }
            case 3:
                var rings: [[Coord]] = []
                for interior in [false, true] {
                    let items = ptrs.filter { $0.rcnm == 130 && ((($0.usag == 2) == interior)) }
                    let (rs, bad) = Self.assembleRings(items, edges: edges, coords: edgeCoords)
                    incomplete += bad
                    for var r in rs {
                        let ccw = Self.signedArea(r) > 0
                        if ccw == interior { r.reverse() }       // 外环逆时针、内环顺时针
                        rings.append(r)
                    }
                }
                // 外环必须排在内环之前（上面循环顺序已保证）
                if !rings.isEmpty { f.geometry = .polygon(rings) }
                for p in ptrs where p.rcnm == 130 && p.mask != 1 && p.usag != 3 {
                    guard let e = edges[p.key], let cs = edgeCoords(e) else { continue }
                    f.boundary.append(cs); f.boundaryKeys.append(p.key)
                    let low = e.quapos.map { (2..<10).contains($0) } ?? false
                    f.boundaryLow.append(low)
                    if low { f.lowAccuracy.append(cs) }
                }
            default: break
            }
            if prim == 3, ["DEPARE", "DRGARE", "LNDARE", "UNSARE"].contains(acr) {
                for p in ptrs where p.rcnm == 130 {
                    var u = edgeUse[p.key] ?? EdgeUse()
                    if acr == "DEPARE" || acr == "DRGARE" { u.depths[rcid] = number(attrs["DRVAL1"]) ?? -1 } else { u.land = true }
                    edgeUse[p.key] = u
                }
            } else if prim == 2, acr == "DEPCNT", let v = number(attrs["VALDCO"]) {
                for p in ptrs where p.rcnm == 130 { var u = edgeUse[p.key] ?? EdgeUse(); u.valdco = v; edgeUse[p.key] = u }
            }
            out.append(f)
        }
        for i in out.indices where !out[i].boundaryKeys.isEmpty {
            out[i].boundaryOnShore = out[i].boundaryKeys.map { edgeUse[$0]?.land == true }
        }
        var dEdges: [S57DepthEdge] = []
        for key in edgeUse.keys.sorted() {
            guard let u = edgeUse[key], !u.depths.isEmpty, let e = edges[key], let cs = edgeCoords(e) else { continue }
            let ds = u.depths.values
            dEdges.append(S57DepthEdge(coords: cs, dA: ds.min()!, dB: u.depths.count > 1 ? ds.max() : nil, land: u.land, valdco: u.valdco))
        }
        depthEdges = dEdges
        features = out; incompleteRings = incomplete; skippedFeatures = skipped
    }

    // MARK: 内部

    struct Node { var xy: [(Int, Int)]; var xyz: [(Int, Int, Int)]; var attv: [AttrRow] = [] }
    struct Edge { var begin: UInt64?; var end: UInt64?; var xy: [(Int, Int)]; var quapos: Int? = nil }
    struct Ptr { var key: UInt64; var rcnm: Int; var ornt: Int; var usag: Int; var mask: Int }

    static func key(_ rcnm: Int, _ rcid: Int) -> UInt64 { UInt64(UInt8(truncatingIfNeeded: rcnm)) << 32 | UInt64(UInt32(truncatingIfNeeded: rcid)) }
    static func nameKey(_ b: [UInt8]) -> UInt64? {
        guard b.count == 5 else { return nil }
        let rcid = Int(b[1]) | Int(b[2]) << 8 | Int(b[3]) << 16 | Int(b[4]) << 24
        return key(Int(b[0]), rcid)
    }
    static func xy(_ r: [String: ISOValue]) -> (Int, Int)? {
        guard let y = r["YCOO"]?.intValue, let x = r["XCOO"]?.intValue else { return nil }
        return (x, y)
    }
    static func xyz(_ r: [String: ISOValue]) -> (Int, Int, Int)? {
        guard let y = r["YCOO"]?.intValue, let x = r["XCOO"]?.intValue, let z = r["VE3D"]?.intValue else { return nil }
        return (x, y, z)
    }

    static func signedArea(_ r: [Coord]) -> Double {
        var a = 0.0
        for i in 0..<r.count { let p = r[i], q = r[(i + 1) % r.count]; a += p.lon * q.lat - q.lon * p.lat }
        return a / 2
    }

    /// 把一组边（按节点 RCID 首尾匹配）拼成闭合环。ORNT=2 表示该边反向使用；找不到后继时再尝试把后续边反向接上。
    static func assembleRings(_ items: [Ptr], edges: [UInt64: Edge], coords: (Edge) -> [Coord]?) -> ([[Coord]], Int) {
        struct Seg { var from: UInt64; var to: UInt64; var cs: [Coord] }
        var segs: [Seg] = []
        for p in items {
            guard let e = edges[p.key], let b = e.begin, let en = e.end, var cs = coords(e) else { continue }
            if p.ornt == 2 { cs.reverse(); segs.append(Seg(from: en, to: b, cs: cs)) } else { segs.append(Seg(from: b, to: en, cs: cs)) }
        }
        var used = [Bool](repeating: false, count: segs.count)
        var byFrom: [UInt64: [Int]] = [:], byTo: [UInt64: [Int]] = [:]
        for (i, s) in segs.enumerated() { byFrom[s.from, default: []].append(i); byTo[s.to, default: []].append(i) }
        var rings: [[Coord]] = [], bad = 0
        for i in 0..<segs.count where !used[i] {
            used[i] = true
            var ring = segs[i].cs, cur = segs[i].to; let start = segs[i].from
            var closed = cur == start
            while !closed {
                if let j = byFrom[cur]?.first(where: { !used[$0] }) {
                    used[j] = true; ring += segs[j].cs.dropFirst(); cur = segs[j].to
                } else if let j = byTo[cur]?.first(where: { !used[$0] }) {      // 方向不一致：反向接上
                    used[j] = true; ring += segs[j].cs.reversed().dropFirst(); cur = segs[j].from
                } else { break }
                closed = cur == start
            }
            if closed, ring.count >= 4 { rings.append(ring) } else { bad += 1 }
        }
        return (rings, bad)
    }

    /// 属性值解码。空值（S-57 的「未知」）返回 nil；DRVAL1 / DRVAL2 / VALSOU 等在 ATTF 里是文本，不乘任何系数。
    static func attr(_ raw: [UInt8], _ type: AttrType, level: Int) -> S57Attr? {
        if raw.isEmpty { return nil }
        let s: String
        switch level {
        case 2: s = String(decoding: stride(from: 0, to: raw.count - 1, by: 2).map { UInt16(raw[$0]) | UInt16(raw[$0 + 1]) << 8 }, as: UTF16.self)
        case 1: s = String(raw.map { Character(Unicode.Scalar($0)) })
        default: s = String(decoding: raw, as: UTF8.self)
        }
        switch type {
        case .int, .enumerated: return Int(s).map(S57Attr.int)
        case .float: return Double(s).flatMap { $0.isFinite ? S57Attr.double($0) : nil }   // nan / inf 会让 JSONSerialization 抛 ObjC 异常（审核 N-05）
        case .list: return .list(s.split(separator: ",").compactMap { Int($0) })
        case .ascii, .string: return .string(s)
        }
    }
}
