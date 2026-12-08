import Testing
import Foundation
@testable import S57Kit

@Suite struct HpglTests {
    @Test func 解析基本指令() {
        let c = S52Hpgl.parse("SPA;SW2;PU100,200;PD300,200,300,400;CI50;")
        #expect(c == [.pen("A"), .width(2), .move(x: 100, y: 200), .line([(300, 200), (300, 400)]), .circle(50)])
    }
    @Test func 多边形与忽略项() {
        let c = S52Hpgl.parse("SPR;ST0;PU600,350;PM0;PD850,450,950,700;PM2;FP;")
        #expect(c == [.pen("R"), .move(x: 600, y: 350), .beginPolygon, .line([(850, 450), (950, 700)]), .endPolygon, .fillPolygon])
    }
    @Test func 多个移动点取最后一个且容忍换行() {
        let c = S52Hpgl.parse("PU1,2,3,4;PD5,6,\n7,8;")
        #expect(c == [.move(x: 3, y: 4), .line([(5, 6), (7, 8)])])
    }
    @Test func 色名引用串() {
        #expect(S52Hpgl.penColours("ALANDF") == ["A": "LANDF"])
        #expect(S52Hpgl.penColours("ACHGRDBCHBLK") == ["A": "CHGRD", "B": "CHBLK"])
        #expect(S52Hpgl.penColours("\\DEPCN") == ["\\": "DEPCN"])
    }
    @Test func 真实表可解析且非空() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Resources/S52/hpgl.json")
        guard let d = try? Data(contentsOf: url) else { return }
        struct Def: Decodable { let h: String; let col: String }
        let t = try JSONDecoder().decode([String: [String: Def]].self, from: d)
        #expect(t["patterns"]?.count == 25 && t["lines"]?.count == 59)
        for (_, def) in (t["patterns"] ?? [:]).merging(t["lines"] ?? [:], uniquingKeysWith: { a, _ in a }) {
            #expect(!S52Hpgl.parse(def.h).isEmpty && !S52Hpgl.penColours(def.col).isEmpty)
        }
    }
}
