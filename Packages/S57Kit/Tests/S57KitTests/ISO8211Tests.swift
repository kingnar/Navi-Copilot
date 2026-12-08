import Testing
import Foundation
@testable import S57Kit

/// 合成 ISO 8211 夹具：按规范手工拼 DDR / DR。
enum Fixture {
    static func pad(_ n: Int, _ w: Int) -> [UInt8] { Array(String(format: "%0\(w)d", n).utf8) }

    /// fields: (tag, data)；返回完整记录字节。
    static func record(id: Character, fieldControl: Int = 9, fields: [(String, [UInt8])]) -> [UInt8] {
        var dir: [UInt8] = [], area: [UInt8] = []
        for (tag, d) in fields {
            var f = d; f.append(0x1E)
            dir += Array(tag.utf8) + pad(f.count, 4) + pad(area.count, 5)
            area += f
        }
        dir.append(0x1E)
        let base = 24 + dir.count
        let total = base + area.count
        var leader: [UInt8] = pad(total, 5)
        leader += [0x33, id.asciiValue!, UInt8(ascii: "E"), UInt8(ascii: "1"), UInt8(ascii: " ")]
        leader += pad(fieldControl, 2) + pad(base, 5) + Array(" ! ".utf8) + [UInt8(ascii: "4"), UInt8(ascii: "5"), UInt8(ascii: "0"), UInt8(ascii: "4")]
        return leader + dir + area
    }

    /// 数据描述字段：控制(9) + 名称 + 1F + 数组描述符 + 1F + 格式。
    static func ddf(name: String, desc: String, format: String) -> [UInt8] {
        Array("1100;&   ".utf8) + Array(name.utf8) + [0x1F] + Array(desc.utf8) + [0x1F] + Array(format.utf8)
    }
}

@Suite struct ISO8211Tests {
    @Test func parsesDDRAndRepeatingFields() throws {
        let ddr = Fixture.record(id: "L", fields: [
            ("0000", Array("0000;&   ".utf8)),
            ("PNTS", Fixture.ddf(name: "points", desc: "*ID!NAME!Y", format: "(b11,A,b24)")),
        ])
        var data1: [UInt8] = [7] + Array("ab".utf8) + [0x1F] + [0xFE, 0xFF, 0xFF, 0xFF]       // y = −2
        data1 += [9] + Array("cde".utf8) + [0x1F] + [0x10, 0, 0, 0]
        let dr = Fixture.record(id: "D", fields: [("PNTS", data1)])
        let f = try ISO8211File(data: Data(ddr + dr))
        #expect(f.records.count == 1)
        let def = try #require(f.defs["PNTS"])
        #expect(def.repeating && def.labels == ["ID", "NAME", "Y"])
        let rows = def.decode(try #require(f.records[0].field("PNTS")))
        #expect(rows.count == 2)
        #expect(rows[0][0] == .int(7) && rows[0][1] == .bytes(Array("ab".utf8)) && rows[0][2] == .int(-2))
        #expect(rows[1][0] == .int(9) && rows[1][1] == .bytes(Array("cde".utf8)) && rows[1][2] == .int(16))
    }

    @Test func bitStringsAndFixedText() throws {
        // NAME = B(40)：5 字节；LNAM = B(64)：8 字节
        let ddr = Fixture.record(id: "L", fields: [
            ("0000", Array("0000;&   ".utf8)),
            ("FSPT", Fixture.ddf(name: "ptr", desc: "*NAME!ORNT", format: "(B(40),b11)")),
            ("FFPT", Fixture.ddf(name: "ptr", desc: "*LNAM!A", format: "(B(64),A(2))")),
        ])
        let fspt: [UInt8] = [120, 1, 0, 0, 0, 1,  130, 2, 0, 0, 0, 2]
        let ffpt: [UInt8] = Array(0..<8) + Array("xy".utf8)
        let f = try ISO8211File(data: Data(ddr + Fixture.record(id: "D", fields: [("FSPT", fspt), ("FFPT", ffpt)])))
        let a = f.defs["FSPT"]!.decode(f.records[0].field("FSPT")!)
        #expect(a.count == 2 && a[0][0] == .bytes([120, 1, 0, 0, 0]) && a[1][1] == .int(2))
        let b = f.defs["FFPT"]!.decode(f.records[0].field("FFPT")!)
        #expect(b[0][0] == .bytes(Array(0..<8)) && b[0][1] == .bytes(Array("xy".utf8)))
    }

    @Test func ucs2TerminatorOnEvenOffsetOnly() throws {
        // 中文「丞」= U+4E1E，小端字节 1E 4E；「丟」= U+4E1F，小端 1F 4E。字节值 0x1E/0x1F 出现在内容里，不得被当作终止符。
        let ddr = Fixture.record(id: "L", fields: [("0000", Array("0000;&   ".utf8)),
                                                    ("NATF", Fixture.ddf(name: "n", desc: "*ATTL!ATVL", format: "(b12,A)"))])
        let text: [UInt8] = [0x1E, 0x4E, 0x1F, 0x4E, 0x41, 0x00]              // 丞丟A
        let data: [UInt8] = [0x04, 0x00] + text + [0x1F, 0x00]               // ATTL=4，值 + UCS-2 终止符
        let f = try ISO8211File(data: Data(ddr + Fixture.record(id: "D", fields: [("NATF", data)])))
        let rows = f.defs["NATF"]!.decode(f.records[0].field("NATF")!, textLevel: 2)
        #expect(rows.count == 1 && rows[0][1] == .bytes(text))
        // 同一内容按 ASCII 级解码会在 1F 处截断（说明夹具确实有区分力）
        let wrong = f.defs["NATF"]!.decode(f.records[0].field("NATF")!, textLevel: 0)
        #expect(wrong[0][1] != .bytes(text))
    }

    @Test func rejectsTruncatedAndBadInput() {
        let ddr = Fixture.record(id: "L", fields: [("0000", Array("0000;&   ".utf8))])
        #expect(throws: ISO8211Error.truncated) { try ISO8211File(data: Data(ddr.dropLast(3))) }
        #expect(throws: ISO8211Error.badLeader) { try ISO8211File(data: Data("zzzzz".utf8 + Array(repeating: 0x20, count: 30))) }
        let dr = Fixture.record(id: "D", fields: [("PNTS", [1])])
        #expect(throws: ISO8211Error.noDDR) { try ISO8211File(data: Data(dr)) }
    }

    @Test func formatParserCoversRepeatsAndNesting() throws {
        #expect(try ISOFieldDef.parseFormat("(b11,b14,2b11)") == [.uint(1), .uint(4), .uint(1), .uint(1)])
        #expect(try ISOFieldDef.parseFormat("(A(3),B(40),b24)") == [.text(width: 3), .bits(40), .sint(4)])
        #expect(try ISOFieldDef.parseFormat("(2(b11,A))") == [.uint(1), .text(width: nil), .uint(1), .text(width: nil)])
        #expect(throws: ISO8211Error.self) { try ISOFieldDef.parseFormat("(B(7))") }       // 位数须为 8 的倍数
        #expect(throws: ISO8211Error.self) { try ISOFieldDef.parseFormat("(b31)") }
        // 审 P11：4 层 × 4096 的嵌套重复不得展开成天文数字
        #expect(throws: ISO8211Error.self) { try ISOFieldDef.parseFormat("(4096(4096(4096(4096(b11)))))") }
    }

    @Test func fuzzedBytesNeverCrash() throws {
        let ddr = Fixture.record(id: "L", fields: [("0000", Array("0000;&   ".utf8)),
                                                    ("PNTS", Fixture.ddf(name: "p", desc: "*ID!NAME", format: "(b11,A)"))])
        let dr = Fixture.record(id: "D", fields: [("PNTS", [1, 0x61, 0x1F, 2, 0x62, 0x1F])])
        let base = ddr + dr
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func rnd() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) }
        for _ in 0..<3000 {
            var m = base
            for _ in 0..<(1 + rnd() % 6) { m[rnd() % m.count] = UInt8(truncatingIfNeeded: rnd()) }
            if rnd() % 4 == 0 { m = Array(m.prefix(rnd() % m.count)) }
            if let f = try? ISO8211File(data: Data(m)) {
                for d in f.defs.values { for r in f.records { for fl in r.fields where fl.tag == d.tag { _ = d.decode(fl.data, textLevel: rnd() % 3) } } }
            }
        }
    }
}

@Suite struct RealChartISO8211Tests {
    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "docs/testdata/s57")
    static func load(_ n: String) -> Data? { try? Data(contentsOf: dir.appending(path: n)) }

    @Test(arguments: ["US5MA22M.000", "US5MA1AM.000", "US5CA13M.000"])
    func parsesNOAASamples(_ name: String) throws {
        guard let d = Self.load(name) else { return }          // 样例不入库（见 docs/testdata/README.md），缺失则跳过
        let f = try ISO8211File(data: d)
        #expect(f.records.count > 10)
        for tag in ["DSID", "DSPM", "VRID", "FRID", "ATTF", "FSPT", "SG2D"] { #expect(f.defs[tag] != nil, "缺少字段定义 \(tag)") }
        #expect(f.records.first?.field("DSID") != nil)
    }
}

/// 审核 N-02/03/04/05/06/28：恶意构造样本不得崩溃、卡死或放大。
@Suite struct MaliciousS57Tests {
    @Test func negativeAndZeroWidthRejected() {
        #expect(throws: ISO8211Error.self) { try ISOFieldDef.parseFormat("(A(-1))") }
        #expect(throws: ISO8211Error.self) { try ISOFieldDef.parseFormat("(A(0))") }
        #expect(throws: ISO8211Error.self) { try ISOFieldDef.parseFormat("(A(9223372036854775807))") }
        #expect(throws: ISO8211Error.self) { try ISOFieldDef.parseFormat("(A(abc))") }
        #expect((try? ISOFieldDef.parseFormat("(A,A(3),A())")) != nil)
    }

    @Test func hugeRepeatCountRejected() {
        #expect(throws: ISO8211Error.self) { try ISOFieldDef.parseFormat("(2000A)") }
        #expect(throws: ISO8211Error.self) { try ISOFieldDef.parseFormat("(1000(2(b11)))") }
    }

    @Test func repeatingFieldAlwaysProgresses() throws {
        let ddr = Fixture.record(id: "L", fields: [
            ("0000", Array("0000;&   ".utf8)),
            ("PNTS", Fixture.ddf(name: "p", desc: "*A", format: "(A)")),
        ])
        // 一堆连续 0x1F：每项都是空串，pos 必须前进，行数 ≤ 字节数
        let dr = Fixture.record(id: "D", fields: [("PNTS", [UInt8](repeating: 0x1F, count: 5000))])
        let f = try ISO8211File(data: Data(ddr + dr))
        let rows = f.defs["PNTS"]!.decode(f.records[0].field("PNTS")!)
        #expect(rows.count <= 5000)
    }

    @Test func negativeRCNMDoesNotTrap() {
        // 负 RCNM 经 key() 不得 trap
        let k = S57Dataset.key(-5, 7)
        #expect(k != 0)
        #expect(S57Dataset.key(130, -1) != 0)
    }

    @Test func nonFiniteAttributeDropped() {
        #expect(S57Dataset.attr(Array("nan".utf8), .float, level: 0) == nil)
        #expect(S57Dataset.attr(Array("inf".utf8), .float, level: 0) == nil)
        #expect(S57Dataset.attr(Array("12.5".utf8), .float, level: 0) == .double(12.5))
    }

    @Test func geoJSONWithNonFinitePropsDoesNotCrash() {
        let f = S57Feature(rcid: 1, objl: 1, acronym: "X", prim: 1, geometry: .point(Coord(lon: 1, lat: 2)), attrs: ["DEPTH": .double(.nan)])
        let d = S57GeoJSON.data([f])
        #expect(!d.isEmpty)
        #expect((try? JSONSerialization.jsonObject(with: d)) != nil)
    }

    @Test func trailingTextNilDoesNotAmplify1024x() throws {
        let ddr = Fixture.record(id: "L", fields: [
            ("0000", Array("0000;&   ".utf8)),
            ("PNTS", Fixture.ddf(name: "p", desc: "*A", format: "(1024A)")),
        ])
        let drNoSep = Fixture.record(id: "D", fields: [("PNTS", [0x41])])
        let f1 = try ISO8211File(data: Data(ddr + drNoSep))
        let rows1 = f1.defs["PNTS"]!.decode(f1.records[0].field("PNTS")!)
        #expect(rows1.count == 1 && rows1[0].count == 1)

        let drWithSep = Fixture.record(id: "D", fields: [("PNTS", [0x41, 0x1F])])
        let f2 = try ISO8211File(data: Data(ddr + drWithSep))
        let rows2 = f2.defs["PNTS"]!.decode(f2.records[0].field("PNTS")!)
        #expect(rows2.count == 1 && rows2[0].count == 2)
    }

    @Test func outOfRangeWGS84CoordsRejected() throws {
        let ddr = Fixture.record(id: "L", fields: [
            ("0000", Array("0000;&   ".utf8)),
            ("DSID", Fixture.ddf(name: "d", desc: "RCNM!RCID!DSNM!EDTN!UPDN!ISDT!INTU", format: "(b11,b14,A,A,A,A,b11)")),
            ("DSSI", Fixture.ddf(name: "s", desc: "DSTR!AALL!NALL", format: "(b11,b11,b11)")),
            ("DSPM", Fixture.ddf(name: "m", desc: "HDAT!VDAT!SDAT!CSCL!DUNI!COUN!COMF!SOMF", format: "(b11,b11,b11,b14,b11,b11,b14,b14)")),
            ("VRID", Fixture.ddf(name: "v", desc: "RCNM!RCID", format: "(b11,b14)")),
            ("SG2D", Fixture.ddf(name: "g", desc: "*YCOO!XCOO", format: "(b24,b24)")),
            ("FRID", Fixture.ddf(name: "f", desc: "RCID!OBJL!PRIM", format: "(b14,b12,b11)")),
            ("FSPT", Fixture.ddf(name: "p", desc: "*NAME!ORNT!USAG!MASK", format: "(B(40),b11,b11,b11)")),
        ])
        func b4(_ v: Int32) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }
        func b2(_ v: UInt16) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }
        let dsid = [UInt8(10)] + b4(1) + Array("TEST\u{1F} 1 \u{1F}0\u{1F}20260101\u{1F}".utf8) + [5]
        let dssi: [UInt8] = [2, 0, 0]
        let dspm = [UInt8(2), 1, 1] + b4(1000) + [1, 1] + b4(1) + b4(1)
        let drMeta = Fixture.record(id: "D", fields: [("DSID", dsid), ("DSSI", dssi), ("DSPM", dspm)])
        let drNode = Fixture.record(id: "D", fields: [("VRID", [110] + b4(1)), ("SG2D", b4(200) + b4(300))])
        let drFeat = Fixture.record(id: "D", fields: [("FRID", b4(1) + b2(1) + [1]), ("FSPT", [110] + b4(1) + [1, 1, 255])])
        let ds = try S57Dataset(data: Data(ddr + drMeta + drNode + drFeat), catalogue: try Catalogue.bundled())
        #expect(ds.metadata.edition == "1")
        #expect(ds.features.first?.geometry == nil)
    }
}
