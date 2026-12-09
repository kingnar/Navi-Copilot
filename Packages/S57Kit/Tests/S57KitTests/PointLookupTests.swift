import Testing
import Foundation
@testable import S57Kit

@Suite struct PointLookupTests {
    // 与生成脚本同格式的最小表：属性多者在前，空属性条目兜底
    let json = #"""
    {"paper":{"BOYLAT":[
      {"a":[["BOYSHP","2"],["COLOUR","3,4,3"]],"i":"SY(BOYCAN82);TE('%s','OBJNAM',2,1,2,'15110',-1,-1,CHBLK,21)","c":"Standard","g":"17010"},
      {"a":[["COLOUR","4"]],"i":"SY(BOYLAT13,ORIENT)","c":"Standard","g":"17010"},
      {"a":[["VALSOU",""]],"i":"SY(X01,45)","c":"Other","g":"1"},
      {"a":[["DRVAL1","?"]],"i":"CS(OBSTRN04)","c":"Other","g":"2"},
      {"a":[],"i":"SY(BOYDEF)","c":"Standard","g":"3"}]}}
    """#

    func lookup() throws -> S52PointLookup { try S52PointLookup(json: Data(json.utf8)) }

    @Test func 属性全满足才命中且取第一个() throws {
        let l = try lookup()
        let m = l.match(acronym: "BOYLAT", attrs: ["BOYSHP": .int(2), "COLOUR": .list([3, 4, 3])])
        #expect(m?.symbol == "BOYCAN82")
        // 列表须逐项一致：[3,4] 不等于 "3,4,3"，落到下一条
        let n = l.match(acronym: "BOYLAT", attrs: ["BOYSHP": .int(2), "COLOUR": .list([3, 4])])
        #expect(n?.symbol == "BOYDEF" || n?.csp == "OBSTRN04")
    }
    @Test func 单值列表与旋转属性() throws {
        let m = try lookup().match(acronym: "BOYLAT", attrs: ["COLOUR": .list([4])])
        #expect(m?.symbol == "BOYLAT13")
        #expect(m?.rotationAttr == "ORIENT")
    }
    @Test func 空值表示须存在且固定角度() throws {
        let m = try lookup().match(acronym: "BOYLAT", attrs: ["VALSOU": .double(3.5)])
        #expect(m?.symbol == "X01")
        #expect(m?.rotationDeg == 45)
    }
    @Test func 问号表示须不存在并解析条件符号过程() throws {
        let m = try lookup().match(acronym: "BOYLAT", attrs: [:])
        #expect(m?.csp == "OBSTRN04")
        #expect(m?.symbol == nil)
        let has = try lookup().match(acronym: "BOYLAT", attrs: ["DRVAL1": .double(1)])
        #expect(has?.symbol == "BOYDEF")
    }
    @Test func 要素文字规则() throws {
        let m = try lookup().match(acronym: "BOYLAT", attrs: ["BOYSHP": .int(2), "COLOUR": .list([3, 4, 3])])
        #expect(m?.text?.format == "%s" && m?.text?.attribute == "OBJNAM" && m?.text?.group == 21)
        #expect(m?.text?.render(["OBJNAM": .string("No 3")]) == "No 3")
        #expect(m?.text?.render([:]) == nil)
        #expect(m?.text?.render(["OBJNAM": .string("")]) == nil)
        let bn = S52PointLookup.TextRule(format: "bn %s", attribute: "OBJNAM", group: 21, hjust: 3, vjust: 1, xoffs: 0, yoffs: 0, colour: nil)
        #expect(bn.render(["OBJNAM": .string("7")]) == "bn 7")
        let kn = S52PointLookup.TextRule(format: "%4.1lf kn", attribute: "CURVEL", group: 31, hjust: 3, vjust: 1, xoffs: 0, yoffs: 0, colour: nil)
        #expect(kn.render(["CURVEL": .double(2.34)]) == " 2.3 kn")
    }
    @Test func 线型与面填充指令() throws {
        let j = #"{"lines":{"DYKCON":[{"a":[],"i":"LS(DASH,2,CHBLK)","c":"Standard","g":"1"}]},"symbolized":{"BUISGL":[{"a":[],"i":"AC(CHBRN);TX(OBJNAM,1,2,2,'15110',0,0,CHBLK,26);LS(SOLD,1,CHBLK)","c":"Standard","g":"2"}]}}"#
        let l = try S52PointLookup(json: Data(j.utf8))
        #expect(l.match(acronym: "DYKCON", attrs: [:], table: .lines)?.line == .init(pattern: .dash, width: 2, colour: "CHBLK"))
        let b = l.match(acronym: "BUISGL", attrs: [:], table: .symbolized)
        #expect(b?.areaColour == "CHBRN")
        #expect(b?.line == .init(pattern: .solid, width: 1, colour: "CHBLK"))
        #expect(b?.text?.attribute == "OBJNAM")
        #expect(l.match(acronym: "DYKCON", attrs: [:], table: .symbolized) == nil)
        let j2 = #"{"symbolized":{"RESARE":[{"a":[],"i":"SY(ESSARE01);LC(ESSARE01)","c":"S","g":"1"}],"LNDRGN":[{"a":[],"i":"AP(MARSHES1)","c":"S","g":"1"}]}}"#
        let l2 = try S52PointLookup(json: Data(j2.utf8))
        #expect(l2.match(acronym: "RESARE", attrs: [:], table: .symbolized)?.complexLine == "ESSARE01")
        #expect(l2.match(acronym: "LNDRGN", attrs: [:], table: .symbolized)?.pattern == "MARSHES1")
    }
    @Test func 参数切分尊重引号() {
        #expect(S52PointLookup.splitArgs("SY(X);TE('a, b','OBJNAM',2)", "TE") == ["'a, b'", "'OBJNAM'", "2"])
        #expect(S52PointLookup.splitArgs("SY(X)", "TE") == nil)
    }
    @Test func 未知物标无结果() throws {
        #expect(try lookup().match(acronym: "NOPE", attrs: [:]) == nil)
    }
    @Test func 真实生成表可解码并命中浮标() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Resources/S52/lookups-s52.json")
        guard let data = try? Data(contentsOf: url) else { return }   // 未生成时跳过
        let l = try S52PointLookup(json: data)
        let m = l.match(acronym: "BOYLAT", attrs: ["BOYSHP": .int(2), "CATLAM": .int(3), "COLOUR": .list([3])])
        #expect(m?.symbol != nil)
    }
}

@Suite struct MultiTextTests {
    @Test func rendersAllTexts() throws {
        let json = #"{"symbolized":{"BRIDGE":[{"a":[],"i":"SY(X);TE('clr cl %4.1lf','VERCCL',3,1,2,'15110',1,0,CHBLK,11);TE('clr op %4.1lf','VERCOP',3,1,2,'15110',1,1,CHBLK,11)","c":"Standard","g":"1"}]}}"#
        let lk = try S52PointLookup(json: Data(json.utf8))
        let m = try #require(lk.match(acronym: "BRIDGE", attrs: [:], table: .symbolized))
        #expect(m.texts.count == 2)
        #expect(m.renderTexts(["VERCCL": .double(12.5), "VERCOP": .double(30)]) == "clr cl 12.5\nclr op 30.0")
        #expect(m.renderTexts(["VERCOP": .double(30)]) == "clr op 30.0")
        #expect(m.renderTexts([:]) == nil)
    }
}

@Suite struct MultiSymbolTests {
    @Test func parsesAllSymbolsWithRotation() throws {
        let json = #"{"symbolized":{"ZZZARE":[{"a":[],"i":"SY(AAA01,ORIENT);SY(BBB02,90);LS(DASH,2,CHMGD)","c":"Standard","g":"1"}]}}"#
        let lk = try S52PointLookup(json: Data(json.utf8))
        let m = try #require(lk.match(acronym: "ZZZARE", attrs: [:], table: .symbolized))
        #expect(m.symbols.count == 2)
        #expect(m.symbols[0] == .init(name: "AAA01", rotationAttr: "ORIENT", rotationDeg: nil))
        #expect(m.symbols[1] == .init(name: "BBB02", rotationAttr: nil, rotationDeg: 90))
        #expect(m.symbol == "AAA01")
    }
}

@Suite struct UnknownObjectTests {
    @Test func unknownAndMalformed() throws {
        let q = "\"######\""   // 物标名 ######
        let json = "{\"paper\":{" + q + ":[{\"a\":[],\"i\":\"SY(QUESMRK1)\",\"c\":\"Standard\",\"g\":\"21010\"}],"
            + "\"DAYMAR\":[{\"a\":[],\"i\":\"SY(TOPSHP09;TE('%s','OBJNAM',2,1,2,'15110',-1,-1,CHBLK,21)\",\"c\":\"Standard\",\"g\":\"1\"}]}}"
        let lk = try S52PointLookup(json: Data(json.utf8))
        #expect(lk.match(acronym: "NEWOBJ", attrs: [:])?.symbol == "QUESMRK1")
        #expect(lk.match(acronym: "M_COVR", attrs: [:]) == nil)
        #expect(lk.match(acronym: "C_AGGR", attrs: [:]) == nil)
        let m = try #require(lk.match(acronym: "DAYMAR", attrs: [:]))
        #expect(m.symbol == "TOPSHP09" && m.symbols.first?.name == "TOPSHP09" && m.texts.count == 1)
    }
}

@Suite struct TextLayoutTests {
    @Test func parsesJustAndOffsets() throws {
        let json = "{\"paper\":{\"X\":[{\"a\":[],\"i\":\"TE('%s','OBJNAM',2,1,2,'15110',-1,-2,CHMGD,21);TX(NATSUR,3,2,2,'15110',1,0,CHBLK,25)\",\"c\":\"Standard\",\"g\":\"1\"}]}}"
        let lk = try S52PointLookup(json: Data(json.utf8))
        let m = try #require(lk.match(acronym: "X", attrs: [:]))
        #expect(m.texts[0].layoutKey == "2|1|-1|-2" && m.texts[0].colour == "CHMGD")
        #expect(m.texts[1].layoutKey == "3|2|1|0" && m.texts[1].colour == "CHBLK" && m.texts[1].group == 25)
    }
}
