import Foundation

/// AIS 6-bit 装甲载荷的位读取器（ITU-R M.1371 / IEC 61162-1 封装规则）。
public struct AISBits: Sendable {
    private var bits: [UInt8]
    public var count: Int { bits.count }

    /// `fillBits` 为语句里声明的末尾填充位数。载荷含非法字符返回 nil。
    public init?(payload: String, fillBits: Int) {
        guard (0...5).contains(fillBits) else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(payload.utf8.count * 6)
        for ch in payload.utf8 {
            var v = Int(ch) - 48
            if v < 0 || v > 71 || (v >= 40 && v < 48) { return nil }   // 合法字符 '0'–'W'、'`'–'w'
            if v >= 48 { v -= 8 }
            for shift in stride(from: 5, through: 0, by: -1) { out.append(UInt8((v >> shift) & 1)) }
        }
        guard out.count >= fillBits else { return nil }
        out.removeLast(fillBits)
        bits = out
    }

    /// 无符号整数；超出载荷长度返回 nil。
    public func uint(_ start: Int, _ length: Int) -> Int? {
        guard length > 0, length <= 62, start >= 0, start + length <= bits.count else { return nil }
        var v = 0
        for i in start..<(start + length) { v = (v << 1) | Int(bits[i]) }
        return v
    }

    /// 二进制补码有符号整数。
    public func int(_ start: Int, _ length: Int) -> Int? {
        guard let u = uint(start, length) else { return nil }
        return u >= (1 << (length - 1)) ? u - (1 << length) : u
    }

    public func flag(_ start: Int) -> Bool? { uint(start, 1).map { $0 == 1 } }

    /// 6-bit ASCII 文本；去掉尾部 `@` 与空格。
    public func text(_ start: Int, chars: Int) -> String? {
        guard start >= 0, start + chars * 6 <= bits.count else { return nil }
        var s = ""
        for i in 0..<chars {
            guard let v = uint(start + i * 6, 6) else { return nil }
            s.unicodeScalars.append(UnicodeScalar(UInt8(v < 32 ? v + 64 : v)))
        }
        while let last = s.last, last == "@" || last == " " { s.removeLast() }
        return s
    }
}
