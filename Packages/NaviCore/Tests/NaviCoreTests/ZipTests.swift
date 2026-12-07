import Testing
import Foundation
import Compression
@testable import NaviCore

/// 构造 ZIP 夹具（stored 或 deflate）。
enum ZipFixture {
    static func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8((v >> (8 * $0)) & 0xFF) } }
    static func deflate(_ d: Data) -> Data {
        var dst = Data(count: d.count + 1024)
        let n = dst.withUnsafeMutableBytes { dp in d.withUnsafeBytes { sp in
            compression_encode_buffer(dp.bindMemory(to: UInt8.self).baseAddress!, dp.count, sp.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB) } }
        return dst.prefix(n)
    }
    static func build(_ files: [(String, Data, Bool)], comment: [UInt8] = [], tweakCD: ((inout [UInt8]) -> Void)? = nil) -> Data {
        var out = [UInt8](), cd = [UInt8]()
        for (name, content, comp) in files {
            let payload = comp ? deflate(content) : content
            let crc = Int(ZipReader.crc32(content)), nm = [UInt8](name.utf8), off = out.count, method = comp ? 8 : 0
            out += le(0x04034B50, 4) + le(20, 2) + le(0, 2) + le(method, 2) + le(0, 4) + le(crc, 4) + le(payload.count, 4) + le(content.count, 4) + le(nm.count, 2) + le(0, 2) + nm + [UInt8](payload)
            cd += le(0x02014B50, 4) + le(20, 2) + le(20, 2) + le(0, 2) + le(method, 2) + le(0, 4) + le(crc, 4) + le(payload.count, 4) + le(content.count, 4) + le(nm.count, 2) + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(off, 4) + nm
        }
        tweakCD?(&cd)
        let cdOff = out.count
        out += cd
        out += le(0x06054B50, 4) + le(0, 2) + le(0, 2) + le(files.count, 2) + le(files.count, 2) + le(cd.count, 4) + le(cdOff, 4) + le(comment.count, 2) + comment
        return Data(out)
    }
}

@Suite struct ZipTests {
    let text = Data(String(repeating: "navi-copilot ", count: 500).utf8)

    @Test func roundTripStoredAndDeflate() throws {
        let z = try ZipReader(data: ZipFixture.build([("a.txt", text, false), ("dir/b.txt", text, true)], comment: Array("hello".utf8)))
        #expect(z.entries.map(\.name) == ["a.txt", "dir/b.txt"])
        for e in z.entries { #expect(try z.read(e) == text) }
    }
    @Test func rejectsZipSlip() {
        for n in ["../evil", "a/../../x", "/abs", "a\\b"] {
            #expect(throws: ZipError.self) { _ = try ZipReader(data: ZipFixture.build([(n, text, false)])) }
        }
    }
    @Test func rejectsEncryptedAndMethods() {
        let enc = ZipFixture.build([("a", text, false)]) { cd in cd[8] |= 1 }
        #expect(throws: ZipError.encrypted) { _ = try ZipReader(data: enc) }
        let m = ZipFixture.build([("a", text, false)]) { cd in cd[10] = 12 }
        #expect(throws: ZipError.unsupportedMethod(12)) { _ = try ZipReader(data: m) }
    }
    @Test func limitsAndBombs() throws {
        var l = ZipReader.Limits(); l.maxEntrySize = 100
        #expect(throws: ZipError.tooLarge) { _ = try ZipReader(data: ZipFixture.build([("a", text, false)]), limits: l) }
        // 声明的大小大于真实解压长度（炸弹 / 损坏）→ 读取时报错
        let lie = ZipFixture.build([("a", text, true)]) { cd in
            let big = ZipFixture.le(text.count + 50, 4); cd.replaceSubrange(24..<28, with: big) }
        let z = try ZipReader(data: lie)
        #expect(throws: ZipError.self) { _ = try z.read(z.entries[0]) }
    }
    @Test func crcMismatchDetected() throws {
        var d = [UInt8](ZipFixture.build([("a", text, false)]))
        d[30 + 1 + 10] ^= 0xFF          // 破坏正文
        let z = try ZipReader(data: Data(d))
        #expect(throws: ZipError.crcMismatch) { _ = try z.read(z.entries[0]) }
    }
    @Test func garbageNeverCrashes() {
        var s: UInt64 = 42
        func rnd() -> Int { s = s &* 6364136223846793005 &+ 1442695040888963407; return Int(s >> 33) }
        let good = [UInt8](ZipFixture.build([("a.txt", text, true), ("b", text, false)]))
        for _ in 0..<2000 {
            var m = good
            for _ in 0..<(1 + rnd() % 6) { m[rnd() % m.count] = UInt8(rnd() & 0xFF) }
            if rnd() % 4 == 0 { m = Array(m.prefix(rnd() % m.count)) }
            if let z = try? ZipReader(data: Data(m)) { for e in z.entries { _ = try? z.read(e) } }
        }
        #expect(throws: ZipError.self) { _ = try ZipReader(data: Data()) }
    }
}

@Suite("审核回归：不可信输入")
struct UntrustedInputTests {
    @Test func forgedHugeDeflateSizeRejectedWithoutAllocation() throws {
        // 声明 400 MB、实际只有几十字节 → 必须在预分配前拒绝
        let tiny = Data(String(repeating: "a", count: 64).utf8)
        let lie = ZipFixture.build([("a", tiny, true)]) { cd in cd.replaceSubrange(24..<28, with: ZipFixture.le(400 << 20, 4)) }
        let z = try ZipReader(data: lie)
        #expect(throws: ZipError.self) { _ = try z.read(z.entries[0]) }
    }

    @Test func forgedEOCDInCommentIgnored() {
        // 注释里塞一个伪 EOCD：长度不到文件尾 → 不被采信
        var fake = [UInt8](); fake += ZipFixture.le(0x06054B50, 4) + [UInt8](repeating: 0, count: 18) + [UInt8](repeating: 0x41, count: 5)   // 伪 EOCD 之后还有字节，长度字段对不上
        let d = ZipFixture.build([("a", Data("x".utf8), false)], comment: fake)
        let z = try? ZipReader(data: d)
        #expect(z?.entries.count == 1)
    }

    @Test func routeDoctypeBypassRejected() {
        let pad = String(repeating: " ", count: 3000)
        let xml = "<?xml version=\"1.0\"?><!-- \(pad) --><!DOCTYPE gpx [<!ENTITY a \"b\">]><gpx><rte><rtept lat=\"1\" lon=\"1\"/></rte></gpx>"
        #expect(throws: RouteImportError.notXML) { _ = try RouteImporter.parse(Data(xml.utf8)) }
        let u16 = Data([0xFF, 0xFE]) + "<gpx/>".data(using: .utf16LittleEndian)!
        #expect(throws: RouteImportError.notXML) { _ = try RouteImporter.parse(u16) }
    }

    @Test func truncatedGPXNotSilentlyAccepted() {
        let xml = "<?xml version=\"1.0\"?><gpx><rte><rtept lat=\"1\" lon=\"1\"/><rtept lat=\"2\" lon=\"2\""
        #expect(throws: (any Error).self) { _ = try RouteImporter.parse(Data(xml.utf8)) }
    }
}
