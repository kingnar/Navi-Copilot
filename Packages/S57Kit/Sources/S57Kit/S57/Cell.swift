import Foundation

/// S-57 更新应用失败。一律 Fail-Closed：任何一条不满足就整份更新作废，图幅保持原状。
public enum S57UpdateError: Error, Equatable {
    case malformed(String)
    case cellMismatch(base: String, update: String)
    case editionMismatch(base: String, update: String)
    case sequenceGap(expected: Int, got: Int)
    case duplicateRecord(String)
    case missingRecord(String)
    case versionMismatch(String)
    case badPointerOperation(String)
    case danglingReference(String)
}

/// 一批更新的应用结果：按顺序应用到第一个失败为止，其后的更新不再尝试（序号已不连续）。
public struct S57UpdateReport: Sendable, Equatable {
    public struct Failure: Sendable, Equatable {
        public var name: String
        public var error: S57UpdateError
    }
    public var applied: [String] = []
    public var failed: Failure?
    public var skipped: [String] = []
    /// 没有应用上的更新文件名（失败的那份 + 其后被跳过的）。
    public var unapplied: [String] { (failed.map { [$0.name] } ?? []) + skipped }
}

/// 指针 / 坐标控制字段（VRPC、SGCC、FFPC、FSPC）：1 插入、2 删除、3 修改；`ix` 为 1 起算的索引，`n` 为项数。
struct PtrCtl: Sendable, Equatable { var ui: Int; var ix: Int; var n: Int }
struct AttrRow: Sendable, Equatable { var code: Int; var raw: [UInt8] }
struct VPtr: Sendable, Equatable { var key: UInt64; var ornt: Int; var usag: Int; var topi: Int; var mask: Int }
struct FPtr: Sendable, Equatable { var lnam: [UInt8]; var rind: Int; var comt: [UInt8] }

/// 空间记录（节点 110 / 120、边 130）。
struct SpatialRec: Sendable {
    var rcnm: Int, rcid: Int, rver: Int, ruin: Int
    var vrpt: [VPtr] = []
    var vrpc: PtrCtl?
    var sg2d: [(Int, Int)] = []
    var sg3d: [(Int, Int, Int)] = []
    var hasSG2D = false, hasSG3D = false
    var sgcc: PtrCtl?
    /// 空间记录属性（ATTV），如 QUAPOS；与要素属性同样保留原始字节。
    var attv: [AttrRow] = []
    var key: UInt64 { S57Dataset.key(rcnm, rcid) }
}

/// 要素记录：属性保持原始字节（解码放到几何组装阶段，需要目录）。
struct FeatureRec: Sendable {
    var rcid: Int, prim: Int, grup: Int, objl: Int, rver: Int, ruin: Int
    var attf: [AttrRow] = []
    var natf: [AttrRow] = []
    var fspt: [S57Dataset.Ptr] = []
    var fspc: PtrCtl?
    var ffpt: [FPtr] = []
    var ffpc: PtrCtl?
}

/// 记录层：一个图幅（基础 + 已应用的更新）的 S-57 记录集合，不含任何几何拼装。
/// 阶段 1：`S57Cell(data:)` 解析 `.000`；`apply(update:)` 依次应用 `.001+`；阶段 2：`S57Dataset(cell:catalogue:)` 组装几何。
public struct S57Cell: Sendable {
    public private(set) var metadata: S57Metadata
    /// 解析时因缺 OBJL / RCID / PRIM 而丢弃的要素记录数。
    public private(set) var skippedRecords: Int
    var spatial: [UInt64: SpatialRec]
    var features: [FeatureRec]
    private var featureIndex: [Int: Int]

    /// 当前已应用到的更新序号（基础图幅为 0）。
    public var updateNumber: Int { Int(metadata.update.trimmingCharacters(in: .whitespaces)) ?? 0 }

    struct ParsedFile {
        var meta: S57Metadata
        var sawDSID: Bool
        var spatial: [SpatialRec]
        var features: [FeatureRec]
        var skipped: Int
    }

    public init(data: Data) throws {
        let pf = try Self.parseFile(data)
        guard pf.sawDSID else { throw S57Error.missingMetadata }
        metadata = pf.meta
        skippedRecords = pf.skipped
        spatial = [:]
        for s in pf.spatial { spatial[s.key] = s }          // 同键后者覆盖，与重构前一致
        features = pf.features
        featureIndex = [:]
        Self.reindex(features, &featureIndex)
    }

    private static func reindex(_ fs: [FeatureRec], _ idx: inout [Int: Int]) {
        idx = [:]
        for (i, f) in fs.enumerated() { idx[f.rcid] = i }
    }

    // MARK: 文件解析（基础与更新共用）

    static func parseFile(_ data: Data) throws -> ParsedFile {
        let iso = try ISO8211File(data: data)
        var meta = S57Metadata()
        var sawDSID = false
        var spatial: [SpatialRec] = [], features: [FeatureRec] = []
        var skipped = 0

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
        func ctl(_ rec: ISORecord, _ tag: String, _ ui: String, _ ix: String, _ n: String) -> PtrCtl? {
            guard let b = rec.field(tag), let r = rowDict(tag, b).first, let u = r[ui]?.intValue else { return nil }
            return PtrCtl(ui: u, ix: r[ix]?.intValue ?? 0, n: r[n]?.intValue ?? 0)
        }

        for rec in iso.records {
            guard iso.records.count <= S57Dataset.maxRecords else { throw S57Error.tooManyRecords }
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
            if let b = rec.field("VRID"), let v = rowDict("VRID", b).first, let rcnm = v["RCNM"]?.intValue, (0...255).contains(rcnm), let rcid = v["RCID"]?.intValue,
               rcnm == 110 || rcnm == 120 || rcnm == 130 {
                var s = SpatialRec(rcnm: rcnm, rcid: rcid, rver: v["RVER"]?.intValue ?? 0, ruin: v["RUIN"]?.intValue ?? 1)
                let g2 = rec.fields("SG2D"), g3 = rec.fields("SG3D")
                s.hasSG2D = !g2.isEmpty; s.hasSG3D = !g3.isEmpty
                s.sg2d = g2.flatMap { rowDict("SG2D", $0) }.compactMap { S57Dataset.xy($0) }
                s.sg3d = g3.flatMap { rowDict("SG3D", $0) }.compactMap { S57Dataset.xyz($0) }
                s.vrpt = rec.fields("VRPT").flatMap { rowDict("VRPT", $0) }.compactMap { p -> VPtr? in
                    guard let nb = p["NAME"]?.bytesValue, let k = S57Dataset.nameKey(nb) else { return nil }
                    return VPtr(key: k, ornt: p["ORNT"]?.intValue ?? 1, usag: p["USAG"]?.intValue ?? 1, topi: p["TOPI"]?.intValue ?? 0, mask: p["MASK"]?.intValue ?? 255)
                }
                for b in rec.fields("ATTV") {
                    for r in rowDict("ATTV", b, level: meta.attrLevel) {
                        guard let code = r["ATTL"]?.intValue, let raw = r["ATVL"]?.bytesValue else { continue }
                        s.attv.append(AttrRow(code: code, raw: raw))
                    }
                }
                s.vrpc = ctl(rec, "VRPC", "VPUI", "VPIX", "NVPT")
                s.sgcc = ctl(rec, "SGCC", "CCUI", "CCIX", "CCNC")
                spatial.append(s)
            }
            if let fb = rec.field("FRID") {
                guard let fr = rowDict("FRID", fb).first, let objl = fr["OBJL"]?.intValue, let rcid = fr["RCID"]?.intValue,
                      let prim = fr["PRIM"]?.intValue else { skipped += 1; continue }
                var f = FeatureRec(rcid: rcid, prim: prim, grup: fr["GRUP"]?.intValue ?? 0, objl: objl, rver: fr["RVER"]?.intValue ?? 0, ruin: fr["RUIN"]?.intValue ?? 1)
                // 属性保持文件顺序；解码级别由组装阶段按 AALL / NALL 决定，这里只取原始字节。
                for (tag, lvl) in [("ATTF", meta.attrLevel), ("NATF", meta.natLevel)] {
                    for b in rec.fields(tag) {
                        for r in rowDict(tag, b, level: lvl) {
                            guard let code = r["ATTL"]?.intValue, let raw = r["ATVL"]?.bytesValue else { continue }
                            if tag == "ATTF" { f.attf.append(AttrRow(code: code, raw: raw)) } else { f.natf.append(AttrRow(code: code, raw: raw)) }
                        }
                    }
                }
                f.fspt = rec.fields("FSPT").flatMap { rowDict("FSPT", $0) }.compactMap { r -> S57Dataset.Ptr? in
                    guard let nb = r["NAME"]?.bytesValue, let k = S57Dataset.nameKey(nb) else { return nil }
                    return S57Dataset.Ptr(key: k, rcnm: Int(nb[0]), ornt: r["ORNT"]?.intValue ?? 1, usag: r["USAG"]?.intValue ?? 1, mask: r["MASK"]?.intValue ?? 255)
                }
                f.ffpt = rec.fields("FFPT").flatMap { rowDict("FFPT", $0) }.compactMap { r -> FPtr? in
                    guard let l = r["LNAM"]?.bytesValue else { return nil }
                    return FPtr(lnam: l, rind: r["RIND"]?.intValue ?? 0, comt: r["COMT"]?.bytesValue ?? [])
                }
                f.fspc = ctl(rec, "FSPC", "FSUI", "FSIX", "NSPT")
                f.ffpc = ctl(rec, "FFPC", "FFUI", "FFIX", "NFPT")
                features.append(f)
            }
        }
        return ParsedFile(meta: meta, sawDSID: sawDSID, spatial: spatial, features: features, skipped: skipped)
    }

    // MARK: 更新应用

    /// 应用一份更新文件（`.001+`）。必须按 UPDN 连续顺序调用；失败时图幅保持原状（原子）。
    public mutating func apply(update data: Data) throws {
        let pf: ParsedFile
        do { pf = try Self.parseFile(data) } catch let e as S57Error { throw S57UpdateError.malformed("更新文件无法解析：\(e)") }
        guard pf.sawDSID else { throw S57UpdateError.malformed("更新文件缺 DSID") }

        func stem(_ s: String) -> String { s.split(separator: ".").first.map(String.init) ?? s }
        guard stem(pf.meta.name) == stem(metadata.name) else { throw S57UpdateError.cellMismatch(base: metadata.name, update: pf.meta.name) }
        guard pf.meta.edition == metadata.edition else { throw S57UpdateError.editionMismatch(base: metadata.edition, update: pf.meta.edition) }
        guard let got = Int(pf.meta.update.trimmingCharacters(in: .whitespaces)) else { throw S57UpdateError.malformed("UPDN 非数字：\(pf.meta.update)") }
        let expected = updateNumber + 1
        guard got == expected else { throw S57UpdateError.sequenceGap(expected: expected, got: got) }

        var work = self
        let danglingBefore = work.danglingCount()
        for s in pf.spatial { try work.applySpatial(s) }
        for f in pf.features { try work.applyFeature(f) }
        guard work.danglingCount() <= danglingBefore else {
            throw S57UpdateError.danglingReference("更新后出现悬空空间引用（\(danglingBefore) → \(work.danglingCount())）")
        }
        work.metadata.update = pf.meta.update
        work.metadata.issueDate = pf.meta.issueDate
        self = work
    }

    /// 按给定顺序应用一批更新；遇到第一个失败即停（该份与其后全部不应用，图幅停在最后一个成功的更新上）。
    public mutating func applyAll(_ updates: [(name: String, data: Data)]) -> S57UpdateReport {
        var report = S57UpdateReport()
        for (i, u) in updates.enumerated() {
            do { try apply(update: u.data); report.applied.append(u.name) }
            catch let e as S57UpdateError {
                report.failed = .init(name: u.name, error: e)
                report.skipped = updates[(i + 1)...].map(\.name)
                return report
            }
            catch {
                report.failed = .init(name: u.name, error: .malformed("\(error)"))
                report.skipped = updates[(i + 1)...].map(\.name)
                return report
            }
        }
        return report
    }

    private static func name(_ rcnm: Int, _ rcid: Int) -> String { "RCNM\(rcnm)/RCID\(rcid)" }

    private mutating func applySpatial(_ s: SpatialRec) throws {
        let key = s.key, label = Self.name(s.rcnm, s.rcid)
        switch s.ruin {
        case 1:
            guard spatial[key] == nil else { throw S57UpdateError.duplicateRecord(label) }
            guard s.rver == 1 else { throw S57UpdateError.versionMismatch("\(label) 插入版本应为 1，实为 \(s.rver)") }
            var n = s; n.vrpc = nil; n.sgcc = nil
            spatial[key] = n
        case 2:
            guard spatial.removeValue(forKey: key) != nil else { throw S57UpdateError.missingRecord(label) }
        case 3:
            guard var cur = spatial[key] else { throw S57UpdateError.missingRecord(label) }
            guard s.rver == cur.rver + 1 else { throw S57UpdateError.versionMismatch("\(label) 版本应为 \(cur.rver + 1)，实为 \(s.rver)") }
            try Self.applyOps(&cur.vrpt, ctl: s.vrpc, items: s.vrpt, what: "\(label) VRPT")
            Self.mergeAttrs(&cur.attv, s.attv)
            if s.sgcc != nil || s.hasSG2D || s.hasSG3D {
                guard s.sgcc != nil else { throw S57UpdateError.badPointerOperation("\(label) 带坐标却缺 SGCC") }
                let use3D = s.hasSG3D || (!s.hasSG2D && !cur.sg3d.isEmpty)
                if use3D { try Self.applyOps(&cur.sg3d, ctl: s.sgcc, items: s.sg3d, what: "\(label) SG3D") }
                else { try Self.applyOps(&cur.sg2d, ctl: s.sgcc, items: s.sg2d, what: "\(label) SG2D") }
            }
            cur.rver = s.rver
            spatial[key] = cur
        default:
            throw S57UpdateError.malformed("\(label) 未知 RUIN=\(s.ruin)")
        }
    }

    private mutating func applyFeature(_ f: FeatureRec) throws {
        let label = "FRID/RCID\(f.rcid)"
        switch f.ruin {
        case 1:
            guard featureIndex[f.rcid] == nil else { throw S57UpdateError.duplicateRecord(label) }
            guard f.rver == 1 else { throw S57UpdateError.versionMismatch("\(label) 插入版本应为 1，实为 \(f.rver)") }
            var n = f; n.fspc = nil; n.ffpc = nil
            features.append(n)
            featureIndex[f.rcid] = features.count - 1
        case 2:
            guard let i = featureIndex[f.rcid] else { throw S57UpdateError.missingRecord(label) }
            features.remove(at: i)
            Self.reindex(features, &featureIndex)
        case 3:
            guard let i = featureIndex[f.rcid] else { throw S57UpdateError.missingRecord(label) }
            var cur = features[i]
            guard f.rver == cur.rver + 1 else { throw S57UpdateError.versionMismatch("\(label) 版本应为 \(cur.rver + 1)，实为 \(f.rver)") }
            guard f.objl == cur.objl, f.prim == cur.prim else { throw S57UpdateError.malformed("\(label) 修改不得改 OBJL / PRIM") }
            Self.mergeAttrs(&cur.attf, f.attf)
            Self.mergeAttrs(&cur.natf, f.natf)
            try Self.applyOps(&cur.fspt, ctl: f.fspc, items: f.fspt, what: "\(label) FSPT")
            try Self.applyOps(&cur.ffpt, ctl: f.ffpc, items: f.ffpt, what: "\(label) FFPT")
            cur.rver = f.rver
            features[i] = cur
        default:
            throw S57UpdateError.malformed("\(label) 未知 RUIN=\(f.ruin)")
        }
    }

    /// 属性合并：值为单字节 0x7F 表示删除该属性，否则替换或追加。
    static func mergeAttrs(_ cur: inout [AttrRow], _ upd: [AttrRow]) {
        for r in upd {
            if r.raw == [0x7F] { cur.removeAll { $0.code == r.code } }
            else if let i = cur.firstIndex(where: { $0.code == r.code }) { cur[i] = r }
            else { cur.append(r) }
        }
    }

    /// 通用「插入 / 删除 / 修改」：索引 1 起算；插入后首个新项落在 `ix`。
    static func applyOps<T>(_ list: inout [T], ctl: PtrCtl?, items: [T], what: String) throws {
        guard let c = ctl else {
            guard items.isEmpty else { throw S57UpdateError.badPointerOperation("\(what) 带项却缺控制字段") }
            return
        }
        guard c.ix >= 1, c.n >= 0 else { throw S57UpdateError.badPointerOperation("\(what) 非法索引 ix=\(c.ix) n=\(c.n)") }
        let at = c.ix - 1
        switch c.ui {
        case 1:
            guard at <= list.count, items.count == c.n else { throw S57UpdateError.badPointerOperation("\(what) 插入越界或项数不符") }
            list.insert(contentsOf: items, at: at)
        case 2:
            guard at + c.n <= list.count, items.isEmpty else { throw S57UpdateError.badPointerOperation("\(what) 删除越界") }
            list.removeSubrange(at..<at + c.n)
        case 3:
            guard at + c.n <= list.count, items.count == c.n else { throw S57UpdateError.badPointerOperation("\(what) 修改越界或项数不符") }
            list.replaceSubrange(at..<at + c.n, with: items)
        default:
            throw S57UpdateError.badPointerOperation("\(what) 未知更新指令 \(c.ui)")
        }
    }

    /// 要素 → 空间记录、边 → 节点的悬空引用总数。
    func danglingCount() -> Int {
        var n = 0
        for f in features { for p in f.fspt where spatial[p.key] == nil { n += 1 } }
        for s in spatial.values where s.rcnm == 130 { for p in s.vrpt where spatial[p.key] == nil { n += 1 } }
        return n
    }
}
