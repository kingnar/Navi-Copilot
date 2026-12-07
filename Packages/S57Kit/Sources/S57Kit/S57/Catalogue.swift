import Foundation

public enum AttrType: String, Sendable { case enumerated = "E", list = "L", float = "F", int = "I", ascii = "A", string = "S" }

public struct ObjectClass: Sendable { public let code: Int; public let name: String; public let acronym: String }
public struct AttributeDef: Sendable { public let code: Int; public let name: String; public let acronym: String; public let type: AttrType }

/// S-57 对象类 / 属性码表（来自 GDAL 的 CSV，MIT）。
public struct Catalogue: Sendable {
    public let objects: [Int: ObjectClass]
    public let attributes: [Int: AttributeDef]
    public let attributeByAcronym: [String: AttributeDef]

    public init(objectsCSV: String, attributesCSV: String) {
        var o: [Int: ObjectClass] = [:], a: [Int: AttributeDef] = [:]
        for r in Self.rows(objectsCSV).dropFirst() where r.count >= 3 {
            if let c = Int(r[0]) { o[c] = ObjectClass(code: c, name: r[1], acronym: r[2]) }
        }
        for r in Self.rows(attributesCSV).dropFirst() where r.count >= 4 {
            if let c = Int(r[0]), let t = AttrType(rawValue: r[3]) { a[c] = AttributeDef(code: c, name: r[1], acronym: r[2], type: t) }
        }
        objects = o; attributes = a
        attributeByAcronym = Dictionary(a.values.map { ($0.acronym, $0) }, uniquingKeysWith: { x, _ in x })
    }

    public static func bundled() throws -> Catalogue {
        guard let u1 = Bundle.module.url(forResource: "s57objectclasses", withExtension: "csv"),
              let u2 = Bundle.module.url(forResource: "s57attributes", withExtension: "csv"),
              let s1 = try? String(contentsOf: u1, encoding: .utf8), let s2 = try? String(contentsOf: u2, encoding: .utf8) else {
            throw S57Error.catalogueMissing
        }
        return Catalogue(objectsCSV: s1, attributesCSV: s2)
    }

    /// 最小 CSV 解析：支持双引号字段与其中的逗号 / 引号转义。
    static func rows(_ text: String) -> [[String]] {
        var out: [[String]] = [], row: [String] = [], cur = "", q = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if q {
                if c == "\"" { if i + 1 < chars.count, chars[i + 1] == "\"" { cur.append("\""); i += 1 } else { q = false } }
                else { cur.append(c) }
            } else if c == "\"" { q = true }
            else if c == "," { row.append(cur); cur = "" }
            else if c == "\n" || c == "\r" {
                if c == "\r", i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
                row.append(cur); cur = ""
                if !(row.count == 1 && row[0].isEmpty) { out.append(row) }
                row = []
            } else { cur.append(c) }
            i += 1
        }
        if !cur.isEmpty || !row.isEmpty { row.append(cur); out.append(row) }
        return out
    }
}
