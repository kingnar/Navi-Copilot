import Testing
@testable import S57Kit

@Suite struct HazardTests {
    func ev(_ a: String, _ csp: String, _ attrs: [String: S57Attr]) -> S57Hazard.Result? { S57Hazard.evaluate(acronym: a, csp: csp, attrs: attrs) }

    @Test func 障碍物有水深值取静态符号() {
        #expect(ev("OBSTRN", "OBSTRN04", ["VALSOU": .double(5), "WATLEV": .int(3)])?.symbol == "DANGER52")
        #expect(ev("OBSTRN", "OBSTRN04", ["VALSOU": .double(25)])?.symbol == "DANGER52")
        #expect(ev("OBSTRN", "OBSTRN04", ["VALSOU": .double(5)])?.symbol == "DANGER01")
        #expect(ev("OBSTRN", "OBSTRN04", ["VALSOU": .double(5), "WATLEV": .int(1)])?.symbol == "LNDARE01")
    }
    @Test func 障碍物无水深值按水位属性() {
        #expect(ev("OBSTRN", "OBSTRN04", [:])?.symbol == "OBSTRN01")
        #expect(ev("OBSTRN", "OBSTRN04", ["WATLEV": .int(4)])?.symbol == "OBSTRN03")
        #expect(ev("OBSTRN", "OBSTRN04", ["WATLEV": .int(2)])?.symbol == "OBSTRN11")
    }
    @Test func 礁石符号() {
        #expect(ev("UWTROC", "OBSTRN04", [:])?.symbol == "UWTROC04")
        #expect(ev("UWTROC", "OBSTRN04", ["WATLEV": .int(3)])?.symbol == "UWTROC03")
        #expect(ev("UWTROC", "OBSTRN04", ["VALSOU": .double(3), "WATLEV": .int(4)])?.symbol == "UWTROC04")
        #expect(ev("UWTROC", "OBSTRN04", ["VALSOU": .double(3)])?.symbol == "DANGER51")
    }
    @Test func 缺省深度与候选() {
        // 无 VALSOU、WATLEV 缺省 → −15，按危险处理，是候选
        let r = ev("OBSTRN", "OBSTRN04", [:])
        #expect(r?.depthValue == -15)
        #expect(r?.isolatedCandidate == true)
        #expect(ev("OBSTRN", "OBSTRN04", ["CATOBS": .int(6)])?.depthValue == 0.01)
        #expect(ev("OBSTRN", "OBSTRN04", ["WATLEV": .int(5)])?.depthValue == 0)
        // EXPSOU=1（深度小于所示值）与干出都不是候选
        #expect(ev("OBSTRN", "OBSTRN04", ["VALSOU": .double(4), "EXPSOU": .int(1)])?.isolatedCandidate == false)
        #expect(ev("OBSTRN", "OBSTRN04", ["VALSOU": .double(4), "WATLEV": .int(2)])?.isolatedCandidate == false)
    }
    @Test func 沉船符号与浅水双符号() {
        let w = ev("WRECKS", "WRECKS02", ["VALSOU": .double(8)])
        #expect(w?.symbol == "DANGER52")
        #expect(w?.shallowSymbol == "DANGER51")
        #expect(ev("WRECKS", "WRECKS02", ["CATWRK": .int(1), "WATLEV": .int(3)])?.symbol == "WRECKS04")
        #expect(ev("WRECKS", "WRECKS02", ["CATWRK": .int(2), "WATLEV": .int(3)])?.symbol == "WRECKS05")
        #expect(ev("WRECKS", "WRECKS02", ["CATWRK": .int(4), "WATLEV": .int(3)])?.symbol == "WRECKS01")
        #expect(ev("WRECKS", "WRECKS02", ["CATWRK": .int(1), "WATLEV": .int(2)])?.symbol == "WRECKS01")
        #expect(ev("WRECKS", "WRECKS02", ["CATWRK": .int(1)])?.symbol == nil)
        // 沉船缺省深度：CATWRK 1 → 20（安全），2 → 0（危险）
        #expect(ev("WRECKS", "WRECKS02", ["CATWRK": .int(1)])?.depthValue == 20)
        #expect(ev("WRECKS", "WRECKS02", ["CATWRK": .int(2)])?.depthValue == 0)
    }
    @Test func 其他条件符号过程不处理() {
        #expect(ev("LIGHTS", "LIGHTS06", [:]) == nil)
    }
    @Test func 所在水深面取最大DRVAL1且支持内环() {
        func area(_ d1: Double, _ rings: [[Coord]]) -> S57Hazard.DepthArea {
            let f = S57Feature(rcid: 1, objl: 42, acronym: "DEPARE", prim: 3, geometry: .polygon(rings), attrs: ["DRVAL1": .double(d1)])
            return S57Hazard.DepthArea(feature: f)!
        }
        func sq(_ a: Double, _ b: Double) -> [Coord] { [Coord(lon: a, lat: a), Coord(lon: b, lat: a), Coord(lon: b, lat: b), Coord(lon: a, lat: b), Coord(lon: a, lat: a)] }
        let big = area(5, [sq(0, 10)]), deep = area(12, [sq(2, 4)]), holed = area(30, [sq(0, 10), sq(1, 9)])
        #expect(S57Hazard.hostDepth(at: Coord(lon: 3, lat: 3), in: [big, deep]) == 12)
        #expect(S57Hazard.hostDepth(at: Coord(lon: 6, lat: 6), in: [big, deep]) == 5)
        #expect(S57Hazard.hostDepth(at: Coord(lon: 20, lat: 20), in: [big, deep]) == nil)
        // 点落在内环（洞）里：不属于该面
        #expect(S57Hazard.hostDepth(at: Coord(lon: 5, lat: 5), in: [holed]) == nil)
        #expect(S57Hazard.hostDepth(at: Coord(lon: 0.5, lat: 0.5), in: [holed]) == 30)
    }
}
