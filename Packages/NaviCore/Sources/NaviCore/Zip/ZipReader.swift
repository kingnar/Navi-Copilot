import Foundation
import Compression

public enum ZipError: Error, Equatable {
    case notZip, truncated, zip64Unsupported, encrypted, unsupportedMethod(Int)
    case tooManyEntries, tooLarge, unsafePath(String), corrupt(String), crcMismatch
}

public struct ZipEntry: Sendable, Equatable {
    public let name: String
    public let method: Int
    public let compressedSize: Int
    public let size: Int
    public let crc32: UInt32
    let localOffset: Int
    public var isDirectory: Bool { name.hasSuffix("/") }
}

/// 最小 ZIP 读取器：以 EOCD → 中央目录为唯一目录来源；只支持 stored / deflate；拒绝 ZIP64 与加密；防 zip-slip 与解压炸弹。
public struct ZipReader: Sendable {
    public struct Limits: Sendable {
        public var maxEntries = 20_000
        public var maxEntrySize = 512 << 20
        public var maxTotalSize = 2 << 30
        public init() {}
    }

    public let entries: [ZipEntry]
    private let data: Data
    private let limits: Limits

    public init(data: Data, limits: Limits = Limits()) throws {
        self.data = data; self.limits = limits
        let b = [UInt8](data)
        guard b.count >= 22 else { throw ZipError.notZip }
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        // 从尾部向前找 EOCD（最多回溯注释 65535 字节）
        var e = -1
        var i = b.count - 22
        let lowest = max(0, b.count - 22 - 65535)
        while i >= lowest {
            // 注释长度必须恰好延伸到文件尾，避免注释里伪造的 EOCD 签名被采信（审 P11）
            if b[i] == 0x50, b[i + 1] == 0x4B, b[i + 2] == 5, b[i + 3] == 6, i + 22 + u16(i + 20) == b.count { e = i; break }
            i -= 1
        }
        guard e >= 0 else { throw ZipError.notZip }
        let total = u16(e + 10), cdSize = u32(e + 12), cdOff = u32(e + 16)
        if total == 0xFFFF || cdSize == 0xFFFFFFFF || cdOff == 0xFFFFFFFF { throw ZipError.zip64Unsupported }
        guard total <= limits.maxEntries else { throw ZipError.tooManyEntries }
        guard cdOff >= 0, cdOff + cdSize <= e else { throw ZipError.corrupt("中央目录越界") }
        var p = cdOff
        var list: [ZipEntry] = []
        var sum = 0
        for _ in 0..<total {
            guard p + 46 <= b.count, u32(p) == 0x02014B50 else { throw ZipError.corrupt("中央目录项签名") }
            let flags = u16(p + 8), method = u16(p + 10)
            let crc = UInt32(truncatingIfNeeded: u32(p + 16)), csz = u32(p + 20), sz = u32(p + 24)
            let nlen = u16(p + 28), xlen = u16(p + 30), clen = u16(p + 32), off = u32(p + 42)
            guard p + 46 + nlen + xlen + clen <= b.count else { throw ZipError.truncated }
            if flags & 1 != 0 { throw ZipError.encrypted }
            if csz == 0xFFFFFFFF || sz == 0xFFFFFFFF || off == 0xFFFFFFFF { throw ZipError.zip64Unsupported }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            guard method == 0 || method == 8 else { throw ZipError.unsupportedMethod(method) }
            try Self.checkPath(name)
            guard sz <= limits.maxEntrySize else { throw ZipError.tooLarge }
            sum += sz
            guard sum <= limits.maxTotalSize else { throw ZipError.tooLarge }
            list.append(ZipEntry(name: name, method: method, compressedSize: csz, size: sz, crc32: crc, localOffset: off))
            p += 46 + nlen + xlen + clen
        }
        entries = list
    }

    /// zip-slip 守卫：拒绝绝对路径、`..` 段、反斜杠、NUL。
    static func checkPath(_ n: String) throws {
        if n.isEmpty || n.hasPrefix("/") || n.contains("\\") || n.contains("\0") { throw ZipError.unsafePath(n) }
        if n.split(separator: "/", omittingEmptySubsequences: false).contains("..") { throw ZipError.unsafePath(n) }
    }

    public func read(_ entry: ZipEntry) throws -> Data {
        let b = data
        func u16(_ o: Int) -> Int { Int(b[b.startIndex + o]) | Int(b[b.startIndex + o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        let o = entry.localOffset
        guard o >= 0, o + 30 <= b.count, u32(o) == 0x04034B50 else { throw ZipError.corrupt("本地头签名") }
        let start = o + 30 + u16(o + 26) + u16(o + 28)
        guard start >= 0, start + entry.compressedSize <= b.count else { throw ZipError.truncated }
        let raw = b.subdata(in: (b.startIndex + start)..<(b.startIndex + start + entry.compressedSize))
        var out: Data
        if entry.method == 0 {
            guard raw.count == entry.size else { throw ZipError.corrupt("stored 大小不符") }
            out = raw
        } else {
            out = try Self.inflate(raw, expected: entry.size)
        }
        guard Self.crc32(out) == entry.crc32 else { throw ZipError.crcMismatch }
        return out
    }

    static func inflate(_ raw: Data, expected: Int) throws -> Data {
        if expected == 0 { return Data() }
        // deflate 理论压缩比上限约 1032:1；声明大小远超此界即为伪造，拒绝预分配（审 P11：数十字节畸形 ZIP 声明 512 MB）
        guard expected <= raw.count * 1100 + 4096 else { throw ZipError.corrupt("声明大小与压缩数据不成比例") }
        var dst = Data(count: expected)
        let n = dst.withUnsafeMutableBytes { d -> Int in
            raw.withUnsafeBytes { s -> Int in
                guard let sp = s.bindMemory(to: UInt8.self).baseAddress, let dp = d.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dp, expected, sp, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        // 解出的字节数必须恰为声明大小（防止声明与内容不符的炸弹 / 截断）
        guard n == expected else { throw ZipError.corrupt("deflate 解压长度 \(n) ≠ 声明 \(expected)") }
        return dst
    }

    static let crcTable: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    public static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for x in d { c = crcTable[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
}
