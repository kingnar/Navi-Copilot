import Foundation

public enum ISO8211Error: Error, Equatable {
    case truncated, badLeader, badDirectory, badFormat(String), tooLarge, noDDR
}

/// 解码后的子字段值。字符串一律以原始字节返回（编码由 S-57 层按 AALL / NALL 决定）。
public enum ISOValue: Equatable, Sendable {
    case int(Int)
    case real(Double)
    case bytes([UInt8])

    public var intValue: Int? { if case .int(let v) = self { v } else { nil } }
    public var bytesValue: [UInt8]? { if case .bytes(let b) = self { b } else { nil } }
}

/// 数据描述字段里的一个格式项（重复计数已展开）。
enum FormatItem: Equatable, Sendable {
    case text(width: Int?)        // A(w) / I(w) / R(w)：width 为 nil 表示变长，以 0x1F 结束
    case bits(Int)                // B(n)：n 位（S-57：NAME = B(40) 5 字节，LNAM = B(64) 8 字节）
    case uint(Int)                // b1w：无符号小端整数，w 字节
    case sint(Int)                // b2w：有符号小端整数，w 字节
}

public struct ISOFieldDef: Sendable {
    public let tag: String
    public let name: String
    public let labels: [String]
    let formats: [FormatItem]
    /// 数组描述符以 `*` 开头：字段内是重复的子字段组。
    public let repeating: Bool

    static func parseFormat(_ s: String) throws -> [FormatItem] {
        var text = s.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("(") && text.hasSuffix(")") { text = String(text.dropFirst().dropLast()) }
        return try expand(text, depth: 0)
    }

    /// 单个字段格式展开后的项数上限：真实 S-57 DDR 只有个位数项，放宽到 1024 足够，防「单字节字段展开上万项 × 海量记录」卡死（审核 N-28）。
    static let maxFormatItems = 1024
    /// 定宽文本 A(w) 的宽度上限（审核 N-02）。
    static let maxTextWidth = 65_535

    private static func expand(_ text: String, depth: Int) throws -> [FormatItem] {
        guard depth < 4 else { throw ISO8211Error.badFormat(text) }
        var items: [FormatItem] = []
        for tok in splitTop(text) where !tok.isEmpty {
            var rest = Substring(tok)
            var count = 1
            let digits = rest.prefix { $0.isNumber }
            if !digits.isEmpty, let n = Int(digits), rest.dropFirst(digits.count).first.map({ $0 == "(" || $0.isLetter }) == true {
                // 前导数字：仅当后面是类型字母或括号才视为重复计数（b11 这类以字母开头，不受影响）
                count = n; rest = rest.dropFirst(digits.count)
            }
            guard count <= 1024 else { throw ISO8211Error.badFormat(tok) }
            var sub: [FormatItem]
            if rest.first == "(" {
                guard rest.last == ")" else { throw ISO8211Error.badFormat(tok) }
                sub = try expand(String(rest.dropFirst().dropLast()), depth: depth + 1)
            } else {
                sub = [try single(rest)]
            }
            guard items.count + count * sub.count <= Self.maxFormatItems else { throw ISO8211Error.badFormat(tok) }   // 嵌套重复总数上限（审 P11）
            for _ in 0..<count { items += sub }
        }
        return items
    }

    private static func splitTop(_ s: String) -> [String] {
        var out: [String] = [], cur = "", depth = 0
        for ch in s {
            if ch == "(" { depth += 1 } else if ch == ")" { depth -= 1 }
            if ch == "," && depth == 0 { out.append(cur); cur = "" } else { cur.append(ch) }
        }
        out.append(cur); return out
    }

    private static func single(_ t: Substring) throws -> FormatItem {
        guard let k = t.first else { throw ISO8211Error.badFormat(String(t)) }
        let arg = t.dropFirst()
        func paren() -> Int? {
            guard arg.first == "(", arg.last == ")" else { return nil }
            let inner = arg.dropFirst().dropLast()
            return inner.isEmpty ? nil : Int(inner)
        }
        switch k {
        case "A", "I", "R", "S", "C":
            let w = paren()
            // 括号里有内容却不是 1...maxTextWidth 的整数（A(-1)、A(0)、A(99999999999) 等）一律拒绝；A / A() 才是变长
            if arg.first == "(" {
                guard arg.last == ")" else { throw ISO8211Error.badFormat(String(t)) }
                if !arg.dropFirst().dropLast().isEmpty { guard let w, (1...maxTextWidth).contains(w) else { throw ISO8211Error.badFormat(String(t)) } }
            } else if !arg.isEmpty { throw ISO8211Error.badFormat(String(t)) }
            return .text(width: w)
        case "B":
            guard let n = paren(), n > 0, n % 8 == 0, n <= 512 else { throw ISO8211Error.badFormat(String(t)) }
            return .bits(n)
        case "b":
            guard arg.count == 2, let kind = arg.first, let w = Int(arg.dropFirst()), (1...8).contains(w), kind == "1" || kind == "2" else {
                throw ISO8211Error.badFormat(String(t))
            }
            return kind == "1" ? .uint(w) : .sint(w)
        default: throw ISO8211Error.badFormat(String(t))
        }
    }

    /// 解码字段数据（不含结尾的 0x1E）。`textLevel`：0 ASCII、1 Latin-1、2 UCS-2 小端（变长文本以偶数偏移的 1F 00 结束）。
    /// 返回每组子字段的值（非重复字段只有一组）。越界时返回已解出的部分并停止，不崩溃。
    public func decode(_ data: [UInt8], textLevel: Int = 0) -> [[ISOValue]] {
        var rows: [[ISOValue]] = []
        var pos = 0
        var allowOneEmptyTrailingText = false
        guard !formats.isEmpty else { return rows }
        repeat {
            var row: [ISOValue] = []
            let rowStart = pos
            for f in formats {
                let isTextNil: Bool = { if case .text(nil) = f { return true } else { return false } }()
                guard pos < data.count || (isTextNil && allowOneEmptyTrailingText) else {
                    return rows + (row.isEmpty ? [] : [row])
                }
                if pos >= data.count {
                    allowOneEmptyTrailingText = false
                    row.append(.bytes([]))
                    continue
                }
                allowOneEmptyTrailingText = false
                switch f {
                case .text(let w):
                    if let w {
                        guard w >= 0, w <= data.count - pos else { return rows + (row.isEmpty ? [] : [row]) }
                        row.append(.bytes(Array(data[pos..<pos + w]))); pos += w
                    } else {
                        let (s, next, hitDelimiter) = Self.readDelimited(data, from: pos, wide: textLevel == 2)
                        row.append(.bytes(s)); pos = next
                        allowOneEmptyTrailingText = hitDelimiter && (pos == data.count)
                    }
                case .bits(let n):
                    let w = n / 8
                    guard pos + w <= data.count else { return rows + (row.isEmpty ? [] : [row]) }
                    row.append(.bytes(Array(data[pos..<pos + w]))); pos += w
                case .uint(let w):
                    guard pos + w <= data.count else { return rows + (row.isEmpty ? [] : [row]) }
                    var v: UInt64 = 0
                    for i in (0..<w).reversed() { v = v << 8 | UInt64(data[pos + i]) }
                    row.append(.int(Int(truncatingIfNeeded: v))); pos += w
                case .sint(let w):
                    guard pos + w <= data.count else { return rows + (row.isEmpty ? [] : [row]) }
                    var v: UInt64 = 0
                    for i in (0..<w).reversed() { v = v << 8 | UInt64(data[pos + i]) }
                    if w < 8, v & (1 << UInt64(w * 8 - 1)) != 0 { v |= ~0 << UInt64(w * 8) }
                    row.append(.int(Int(Int64(bitPattern: v)))); pos += w
                }
            }
            rows.append(row)
            if pos <= rowStart { break }   // 本轮没前进（理论上宽度已校验不会发生）：强制终止，杜绝死循环（审核 N-03）
        } while repeating && pos < data.count
        return rows
    }

    /// 读到单元分隔符 0x1F（UCS-2 时为偶数偏移上的 1F 00）；没有分隔符则读到末尾。返回内容、下一个位置及是否命中分隔符。
    static func readDelimited(_ d: [UInt8], from p: Int, wide: Bool) -> ([UInt8], Int, Bool) {
        if wide {
            var i = p
            while i + 1 < d.count {
                if d[i] == 0x1F && d[i + 1] == 0 { return (Array(d[p..<i]), i + 2, true) }
                i += 2
            }
            return (Array(d[p..<min(d.count, d.count - (d.count - p) % 2)]), d.count, false)
        }
        var i = p
        while i < d.count { if d[i] == 0x1F { return (Array(d[p..<i]), i + 1, true) }; i += 1 }
        return (Array(d[p...]), d.count, false)
    }
}

public struct ISORecord: Sendable {
    public let fields: [(tag: String, data: [UInt8])]
    public func field(_ tag: String) -> [UInt8]? { fields.first { $0.tag == tag }?.data }
    public func fields(_ tag: String) -> [[UInt8]] { fields.filter { $0.tag == tag }.map(\.data) }
}

/// ISO/IEC 8211 文件读取器。输入一律当不可信：所有偏移与长度都做边界检查，记录数与字段数设上限。
public struct ISO8211File: Sendable {
    public static let maxRecords = 2_000_000
    public static let maxFieldsPerRecord = 4096

    public private(set) var defs: [String: ISOFieldDef] = [:]
    public private(set) var records: [ISORecord] = []

    public init(data: Data) throws {
        let b = [UInt8](data)
        var pos = 0
        var haveDDR = false
        while pos < b.count {
            guard records.count < Self.maxRecords else { throw ISO8211Error.tooLarge }
            guard pos + 24 <= b.count else { throw ISO8211Error.truncated }
            guard let recLen = Self.num(b, pos, 5), recLen >= 24 else { throw ISO8211Error.badLeader }
            guard pos + recLen <= b.count else { throw ISO8211Error.truncated }
            let rec = Array(b[pos..<pos + recLen])
            pos += recLen
            let id = rec[6]
            if id == UInt8(ascii: "L") {
                try parseDDR(rec); haveDDR = true
            } else {
                guard haveDDR else { throw ISO8211Error.noDDR }
                records.append(try parseDR(rec))
            }
        }
        guard haveDDR else { throw ISO8211Error.noDDR }
    }

    private static func num(_ b: [UInt8], _ at: Int, _ n: Int) -> Int? {
        guard at + n <= b.count else { return nil }
        var v = 0
        for i in 0..<n { let c = b[at + i]; guard c >= 0x30 && c <= 0x39 else { return nil }; v = v * 10 + Int(c - 0x30) }
        return v
    }

    private struct Dir { var tag: String; var len: Int; var pos: Int }

    private func directory(_ r: [UInt8]) throws -> (entries: [Dir], base: Int, fieldControl: Int) {
        let fcl = Self.num(r, 10, 2) ?? 0      // 仅 DDR 有意义，DR 里是空格
        guard let base = Self.num(r, 12, 5),
              let sl = Self.num(r, 20, 1), let sp = Self.num(r, 21, 1), let st = Self.num(r, 23, 1),
              sl > 0, sp > 0, st > 0, base >= 24, base <= r.count else { throw ISO8211Error.badLeader }
        var out: [Dir] = []
        var p = 24
        let esz = st + sl + sp
        while p < base {
            if r[p] == 0x1E { break }
            guard p + esz <= base, out.count < Self.maxFieldsPerRecord else { throw ISO8211Error.badDirectory }
            let tag = String(decoding: r[p..<p + st], as: UTF8.self)
            guard let len = Self.num(r, p + st, sl), let fpos = Self.num(r, p + st + sl, sp),
                  base + fpos + len <= r.count else { throw ISO8211Error.badDirectory }
            out.append(Dir(tag: tag, len: len, pos: fpos)); p += esz
        }
        return (out, base, fcl)
    }

    private mutating func parseDDR(_ r: [UInt8]) throws {
        let (dir, base, fcl) = try directory(r)
        for d in dir where d.tag != "0000" {
            var f = Array(r[base + d.pos..<base + d.pos + d.len])
            if f.last == 0x1E { f.removeLast() }
            guard f.count >= fcl else { throw ISO8211Error.badDirectory }
            let rest = Array(f[fcl...])
            let parts = rest.split(separator: 0x1F, maxSplits: 2, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard parts.count >= 3 else { throw ISO8211Error.badDirectory }
            var desc = parts[1]
            let rep = desc.hasPrefix("*"); if rep { desc.removeFirst() }
            let labels = desc.split(separator: "!", omittingEmptySubsequences: false).map(String.init)
            defs[d.tag] = ISOFieldDef(tag: d.tag, name: parts[0], labels: labels, formats: try ISOFieldDef.parseFormat(parts[2]), repeating: rep)
        }
    }

    private func parseDR(_ r: [UInt8]) throws -> ISORecord {
        let (dir, base, _) = try directory(r)
        let fields = dir.map { d -> (tag: String, data: [UInt8]) in
            var f = Array(r[base + d.pos..<base + d.pos + d.len])
            if f.last == 0x1E { f.removeLast() }
            else if f.count >= 2, f.count % 2 == 0, f[f.count - 1] == 0, f[f.count - 2] == 0x1E { f.removeLast(2) }   // Level 2（UCS-2）的双字节字段终止符（审 P13）
            return (d.tag, f)
        }
        return ISORecord(fields: fields)
    }
}
