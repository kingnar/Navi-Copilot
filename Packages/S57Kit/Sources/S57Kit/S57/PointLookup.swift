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
    public enum Table: String, Sendable { case paper, simplified }

    /// 命中结果；`symbol` 来自 `SY(...)`，`csp` 来自 `CS(...)`（条件符号过程，由调用方按名字处理）。
    public struct Match: Sendable, Equatable {
        public let symbol: String?
        public let rotationAttr: String?   // `SY(名,ORIENT)` 里的属性名
        public let rotationDeg: Double?    // `SY(名,90)` 里的固定角度
        public let csp: String?
        public let displayCategory: String
        public let viewingGroup: String
    }

    private let tables: [String: [String: [Entry]]]

    public init(json: Data) throws {
        tables = try JSONDecoder().decode([String: [String: [Entry]]].self, from: json)
    }

    public func match(acronym: String, attrs: [String: S57Attr], table: Table = .paper) -> Match? {
        guard let entries = tables[table.rawValue]?[acronym] else { return nil }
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
        let sy = call("SY")
        var rotAttr: String?, rotDeg: Double?
        if let sy, sy.count > 1 { if let d = Double(sy[1]) { rotDeg = d } else { rotAttr = sy[1] } }
        return Match(symbol: sy?.first, rotationAttr: rotAttr, rotationDeg: rotDeg, csp: call("CS")?.first,
                     displayCategory: e.c, viewingGroup: e.g)
    }
}
