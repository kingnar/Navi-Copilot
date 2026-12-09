import Foundation

/// S-52 点要素查找表匹配（只含「物标 + 属性 → 表达指令」这一层，不含数据本身）。
/// 数据由 `scripts/gen_s52_tables.py --symbols` 从 OpenCPN `chartsymbols.xml` 生成（GPL，个人自用，见 THIRD_PARTY_NOTICES.md），
/// 本包只实现 S-52 PresLib 的匹配规则：同一物标内属性多的条目优先（生成时已排序）；条目的每个属性都满足才算命中，取第一个命中者；
/// 属性值为空 = 该属性须存在（任意值）；`?` = 该属性须不存在；列表型属性须与条目的取值序列逐项一致。
public struct S52PointLookup: Sendable {
    struct Entry: Decodable, Sendable {
        let a: [[String]]   // [[缩写, 值]]
        let i: String       // 表达指令串
        let c: String       // 显示类别
        let g: String       // 观察组
    }
    public enum Table: String, Sendable { case paper, simplified, lines, symbolized, plain }

    /// 命中结果；`symbol` 来自 `SY(...)`，`csp` 来自 `CS(...)`（条件符号过程，由调用方按名字处理）。
    public struct Match: Sendable, Equatable {
        public let symbol: String?
        public let rotationAttr: String?   // `SY(名,ORIENT)` 里的属性名
        public let rotationDeg: Double?    // `SY(名,90)` 里的固定角度
        public let csp: String?
        public let areaColour: String?      // `AC(色名)`：面填充色
        public let line: LineStyle?         // `LS(线型,线宽,色名)`：线 / 面边界
        public let pattern: String?         // `AP(图案名)`：面图案
        public let complexLine: String?     // `LC(线型名)`：复合线型
        public let text: TextRule?          // `TE(...)` / `TX(...)`：要素文字（名称、流速等）；多条时是第一条
        public let texts: [TextRule]        // 全部 `TE` / `TX`（按指令顺序）
        public let symbols: [SymbolRef]     // 全部 `SY(...)`（按指令顺序；`symbol` 等是其第一条）

        /// 渲染全部文字规则，非空的按顺序用换行连接；全部为空返回 nil。
        public func renderTexts(_ attrs: [String: S57Attr]) -> String? {
            let parts = texts.compactMap { $0.render(attrs) }
            return parts.isEmpty ? nil : parts.joined(separator: "\n")
        }
        public let displayCategory: String
        public let viewingGroup: String
    }

    /// 一条 `SY(名[,旋转])`：旋转是固定角度或取自属性。
    public struct SymbolRef: Equatable, Sendable {
        public let name: String
        public let rotationAttr: String?
        public let rotationDeg: Double?
    }

    /// `LS(SOLD|DASH|DOTT, 线宽, 色名)`；线宽单位为 S-52 的 0.32 mm 像素。
    public struct LineStyle: Equatable, Sendable {
        public enum Pattern: String, Sendable { case solid = "SOLD", dash = "DASH", dot = "DOTT" }
        public let pattern: Pattern
        public let width: Int
        public let colour: String
    }

    /// 要素文字规则：`TE('%s','OBJNAM',...)` 的格式串与属性，或 `TX(OBJNAM,...)` 的裸属性；`group` 为 S-52 文字组（21 = 名称等）。
    public struct TextRule: Equatable, Sendable {
        public let format: String
        public let attribute: String
        public let group: Int?
        public let hjust: Int      // 1 居中 / 2 右对齐 / 3 左对齐（枢轴点在文字的哪一侧）
        public let vjust: Int      // 1 底 / 2 中 / 3 顶
        public let xoffs: Int      // 水平偏移，单位 = 平均字宽，正为右
        public let yoffs: Int      // 垂直偏移，单位 = 字高，正为下（OpenCPN 取法）
        public let colour: String? // 色名
        /// 版式串 `h|v|x|y`，供图层按它选锚点与偏移。
        public var layoutKey: String { "\(hjust)|\(vjust)|\(xoffs)|\(yoffs)" }
        /// 按规则格式化属性值；属性缺失或为空返回 nil。仅支持 `%s` 与 `%.1lf` 一类浮点格式。
        public func render(_ attrs: [String: S57Attr]) -> String? {
            guard let v = attrs[attribute] else { return nil }
            switch v {
            case .string(let t): return t.isEmpty ? nil : format.replacingOccurrences(of: "%s", with: t)
            case .int(let i): return format.contains("%s") ? format.replacingOccurrences(of: "%s", with: String(i)) : String(format: format.replacingOccurrences(of: "lf", with: "f"), Double(i))
            case .double(let d): return format.contains("%s") ? format.replacingOccurrences(of: "%s", with: String(d)) : String(format: format.replacingOccurrences(of: "lf", with: "f"), d)
            case .list: return nil
            }
        }
    }

    private let tables: [String: [String: [Entry]]]

    public init(json: Data) throws {
        tables = try JSONDecoder().decode([String: [String: [Entry]]].self, from: json)
    }

    /// 查找表里出现过的全部文字版式串（`h|v|x|y`），供图层按版式建匹配表。
    public var allTextLayouts: Set<String> {
        var out: Set<String> = []
        for (_, objs) in tables { for (_, es) in objs { for e in es where e.i.contains("TE(") || e.i.contains("TX(") {
            for t in Self.parse(e).texts { out.insert(t.layoutKey) }
        } } }
        return out
    }

    public func match(acronym: String, attrs: [String: S57Attr], table: Table = .paper) -> Match? {
        // 查找表里没有的物标按 S-52 画未知物标符号（条目名 `######`）；元数据 `M_*`、集合 `C_*`、制图物标 `$*` 不画
        let unknown = tables[table.rawValue]?[acronym] == nil && !(acronym.hasPrefix("M_") || acronym.hasPrefix("C_") || acronym.hasPrefix("$"))
        guard let entries = tables[table.rawValue]?[unknown ? "######" : acronym] else { return nil }
        for e in entries where e.a.allSatisfy({ Self.satisfied($0[0], $0[1], attrs) }) {
            return Self.parse(e)
        }
        return nil
    }

    static func satisfied(_ name: String, _ want: String, _ attrs: [String: S57Attr]) -> Bool {
        let have = attrs[name]
        if want == "?" { return have == nil }
        guard let have else { return false }
        if want.isEmpty { return true }
        switch have {
        case .int(let i): return String(i) == want
        case .double(let d): return Double(want).map { abs($0 - d) < 1e-6 } ?? false
        case .string(let s): return s == want
        case .list(let l): return l.map(String.init).joined(separator: ",") == want
        }
    }

    static func parse(_ e: Entry) -> Match {
        func call(_ tag: String) -> [String]? {
            guard let r = e.i.range(of: tag + "(") else { return nil }
            let rest = e.i[r.upperBound...]
            guard let end = rest.firstIndex(of: ")") else { return nil }
            return rest[..<end].split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        var sy = call("SY")
        // 个别源数据缺右括号，写成 `SY(TOPSHP09;TE(...`：符号名只取到 `;` 或 `(` 之前
        if sy != nil, let first = sy?.first, let cut = first.firstIndex(where: { $0 == ";" || $0 == "(" }) { sy?[0] = String(first[..<cut]) }
        var rotAttr: String?, rotDeg: Double?
        if let sy, sy.count > 1 { if let d = Double(sy[1]) { rotDeg = d } else { rotAttr = sy[1] } }
        // 版式参数：对齐可能写成 `$JUSTH=3` 这类变量，取等号后的数；缺省左 / 底（S-52 缺省）
        func just(_ a: [String], _ i: Int) -> Int { a.count > i ? Int(a[i].split(separator: "=").last.map(String.init) ?? "") ?? 3 : 3 }
        func int(_ a: [String], _ i: Int) -> Int { a.count > i ? Int(a[i]) ?? 0 : 0 }
        var texts: [TextRule] = []
        for part in e.i.split(separator: ";") {
            let p = String(part).trimmingCharacters(in: .whitespaces)
            if p.hasPrefix("TE("), let te = splitArgs(p, "TE"), te.count >= 2 {
                texts.append(TextRule(format: unquote(te[0]), attribute: unquote(te[1]), group: te.count > 9 ? Int(te[9]) : nil,
                                      hjust: just(te, 2), vjust: just(te, 3), xoffs: int(te, 6), yoffs: int(te, 7), colour: te.count > 8 ? te[8] : nil))
            } else if p.hasPrefix("TX("), let tx = splitArgs(p, "TX"), let a = tx.first {
                texts.append(TextRule(format: "%s", attribute: unquote(a), group: tx.count > 8 ? Int(tx[8]) : nil,
                                      hjust: just(tx, 1), vjust: just(tx, 2), xoffs: int(tx, 5), yoffs: int(tx, 6), colour: tx.count > 7 ? tx[7] : nil))
            }
        }
        let text = texts.first
        var syms: [SymbolRef] = []
        for part in e.i.split(separator: ";") {
            let p = String(part).trimmingCharacters(in: .whitespaces)
            guard p.hasPrefix("SY(") else { continue }
            let a = splitArgs(p, "SY") ?? [String(p.dropFirst(3))]   // 缺右括号时整段就是符号名
            guard let n = a.first, !n.isEmpty else { continue }
            var ra: String?, rd: Double?
            if a.count > 1, !a[1].isEmpty { if let d = Double(a[1]) { rd = d } else { ra = a[1] } }
            syms.append(SymbolRef(name: n, rotationAttr: ra, rotationDeg: rd))
        }
        var ls: LineStyle?
        if let a = splitArgs(e.i, "LS"), a.count >= 3, let p = LineStyle.Pattern(rawValue: a[0]), let w = Int(a[1]) {
            ls = LineStyle(pattern: p, width: w, colour: a[2])
        }
        return Match(symbol: sy?.first, rotationAttr: rotAttr, rotationDeg: rotDeg, csp: call("CS")?.first,
                     areaColour: splitArgs(e.i, "AC")?.first, line: ls, pattern: splitArgs(e.i, "AP")?.first,
                     complexLine: splitArgs(e.i, "LC")?.first, text: text, texts: texts, symbols: syms,
                     displayCategory: e.c, viewingGroup: e.g)
    }

    static func unquote(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }

    /// 取 `TAG(a,b,...)` 的参数，尊重单引号（格式串里可能含逗号）。
    static func splitArgs(_ instr: String, _ tag: String) -> [String]? {
        guard let r = instr.range(of: tag + "(") else { return nil }
        var out: [String] = [], cur = "", quoted = false
        for ch in instr[r.upperBound...] {
            if ch == "'" { quoted.toggle(); cur.append(ch) }
            else if ch == ")" && !quoted { out.append(cur.trimmingCharacters(in: .whitespaces)); return out }
            else if ch == "," && !quoted { out.append(cur.trimmingCharacters(in: .whitespaces)); cur = "" }
            else { cur.append(ch) }
        }
        return nil
    }
}
