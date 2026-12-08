import Foundation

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

    public static let maxRecords = 1_000_000
    /// 全图幅展开坐标总预算：防重复指针把 ~200 KB 文件放大成上亿坐标（审核 N-06）。真实 ENC 远低于此。
    public static let maxExpandedCoordinates = 12_000_000

    public init(data: Data, catalogue: Catalogue) throws {
        let iso = try ISO8211File(data: data)
        var meta = S57Metadata()
        var nodes: [UInt64: Node] = [:], edges: [UInt64: Edge] = [:]
        var featRecs: [ISORecord] = []
        var sawDSID = false

        func rowDict(_ tag: String, _ bytes: [UInt8], level: Int = 0) -> [[String: ISOValue]] {
            guard let d = iso.defs[tag] else { return [] }
            return d.decode(bytes, textLevel: level).map { r in
                var m: [String: ISOValue] = [:]
                for (i, v) in r.enumerated() where i < d.labels.count { m[d.labels[i]] = v }
                return m
            }
        }
        func str(_ v: ISOValue?) -> String {
            String(decoding: v?.bytesValue ?? [], as: UTF8.self)
                .trimmingCharacters(in: .controlCharacters)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        for rec in iso.records {
            guard iso.records.count <= Self.maxRecords else { throw S57Error.tooManyRecords }
            if let b = rec.field("DSID"), let r = rowDict("DSID", b).first {
                sawDSID = true
                guard r["RCNM"]?.intValue == 10 else { throw S57Error.notBaseCell }
                meta.name = str(r["DSNM"]); meta.edition = str(r["EDTN"]); meta.update = str(r["UPDN"])
                meta.issueDate = str(r["ISDT"]); meta.intendedUsage = r["INTU"]?.intValue ?? 0
                if let s = rec.field("DSSI"), let q = rowDict("DSSI", s).first {
                    meta.structure = q["DSTR"]?.intValue ?? 0; meta.attrLevel = q["AALL"]?.intValue ?? 0; meta.natLevel = q["NALL"]?.intValue ?? 0
                    meta.countMeta = q["NOMR"]?.intValue ?? 0; meta.countCartographic = q["NOCR"]?.intValue ?? 0
                    meta.countGeo = q["NOGR"]?.intValue ?? 0; meta.countCollection = q["NOLR"]?.intValue ?? 0
                    meta.countIsolatedNodes = q["NOIN"]?.intValue ?? 0; meta.countConnectedNodes = q["NOCN"]?.intValue ?? 0
                    meta.countEdges = q["NOED"]?.intValue ?? 0; meta.countFaces = q["NOFA"]?.intValue ?? 0
                }
            }
            if let b = rec.field("DSPM"), let r = rowDict("DSPM", b).first {
                meta.horizontalDatum = r["HDAT"]?.intValue ?? 0; meta.verticalDatum = r["VDAT"]?.intValue ?? 0
                meta.soundingDatum = r["SDAT"]?.intValue ?? 0; meta.compilationScale = r["CSCL"]?.intValue ?? 0
                meta.depthUnits = r["DUNI"]?.intValue ?? 0; meta.coordUnits = r["COUN"]?.intValue ?? 0
                if let c = r["COMF"]?.intValue, c > 0 { meta.coordMultiplier = Double(c) }
                if let s = r["SOMF"]?.intValue, s > 0 { meta.soundingMultiplier = Double(s) }
            }
            // RCNM 在 DDR 里可被声明成 b18 得到负值：先限定 0...255 再用（审核 N-04）
            if let b = rec.field("VRID"), let v = rowDict("VRID", b).first, let rcnm = v["RCNM"]?.intValue, (0...255).contains(rcnm), let rcid = v["RCID"]?.intValue {
                let key = Self.key(rcnm, rcid)
                let sg2d = rec.fields("SG2D").flatMap { rowDict("SG2D", $0) }
                let sg3d = rec.fields("SG3D").flatMap { rowDict("SG3D", $0) }
                let vrpt = rec.fields("VRPT").flatMap { rowDict("VRPT", $0) }
                if rcnm == 110 || rcnm == 120 {
                    nodes[key] = Node(xy: sg2d.compactMap { Self.xy($0) }, xyz: sg3d.compactMap { Self.xyz($0) })
                } else if rcnm == 130 {
                    var begin: UInt64?, end: UInt64?
                    for p in vrpt {
                        guard let nb = p["NAME"]?.bytesValue, let k = Self.nameKey(nb) else { continue }
                        if p["TOPI"]?.intValue == 1 { begin = k } else if p["TOPI"]?.intValue == 2 { end = k }
                    }
                    edges[key] = Edge(begin: begin, end: end, xy: sg2d.compactMap { Self.xy($0) })
                }
            }
            if rec.field("FRID") != nil { featRecs.append(rec) }
        }
        guard sawDSID else { throw S57Error.missingMetadata }
        // 拒绝清单（SPEC / 审 P10）：非 WGS-84、非经纬度、非米、非链节点拓扑
        guard meta.horizontalDatum == 2 else { throw S57Error.unsupportedDatum("HDAT=\(meta.horizontalDatum)（需 2=WGS 84）") }
        guard meta.coordUnits == 1 else { throw S57Error.unsupportedDatum("COUN=\(meta.coordUnits)（需 1=经纬度）") }
        guard meta.depthUnits == 1 else { throw S57Error.unsupportedDatum("DUNI=\(meta.depthUnits)（需 1=米）") }
        guard meta.structure == 2 else { throw S57Error.unsupportedTopology(meta.structure) }
        self.metadata = meta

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
        var incomplete = 0, skipped = 0
        var coordBudget = Self.maxExpandedCoordinates
        out.reserveCapacity(featRecs.count)
        for rec in featRecs {
            guard let fr = rowDict("FRID", rec.field("FRID")!).first, let objl = fr["OBJL"]?.intValue, let rcid = fr["RCID"]?.intValue,
                  let prim = fr["PRIM"]?.intValue else { skipped += 1; continue }
            let acr = catalogue.objects[objl]?.acronym ?? "OBJL\(objl)"
            var attrs: [String: S57Attr] = [:]
            for (tag, lvl) in [("ATTF", meta.attrLevel), ("NATF", meta.natLevel)] {
                for b in rec.fields(tag) { for r in rowDict(tag, b, level: lvl) {
                    guard let code = r["ATTL"]?.intValue, let def = catalogue.attributes[code], let raw = r["ATVL"]?.bytesValue else { continue }
                    if let v = Self.attr(raw, def.type, level: lvl) { attrs[def.acronym] = v }
                } }
            }
            let ptrs = rec.fields("FSPT").flatMap { rowDict("FSPT", $0) }.compactMap { r -> Ptr? in
                guard let nb = r["NAME"]?.bytesValue, let k = Self.nameKey(nb) else { return nil }
                return Ptr(key: k, rcnm: Int(nb[0]), ornt: r["ORNT"]?.intValue ?? 1, usag: r["USAG"]?.intValue ?? 1, mask: r["MASK"]?.intValue ?? 255)
            }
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
                for p in ptrs {
                    guard let e = edges[p.key], var cs = edgeCoords(e) else { continue }
                    if p.ornt == 2 { cs.reverse() }
                    if let last = cur.last, last == cs.first { cur += cs.dropFirst() }
                    else { if !cur.isEmpty { parts.append(cur) }; cur = cs }
                }
                if !cur.isEmpty { parts.append(cur) }
                if !parts.isEmpty { f.geometry = .lines(parts) }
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
                f.boundary = ptrs.filter { $0.rcnm == 130 && $0.mask != 1 && $0.usag != 3 }.compactMap { p in
                    guard let e = edges[p.key], let cs = edgeCoords(e) else { return nil }; return cs
                }
            default: break
            }
            out.append(f)
        }
        features = out; incompleteRings = incomplete; skippedFeatures = skipped
    }

    // MARK: 内部

    struct Node { var xy: [(Int, Int)]; var xyz: [(Int, Int, Int)] }
    struct Edge { var begin: UInt64?; var end: UInt64?; var xy: [(Int, Int)] }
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
