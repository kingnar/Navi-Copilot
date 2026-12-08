import Testing
@testable import S57Kit

@Suite struct LightTests {
    @Test func 单色闪光符号() {
        #expect(S57Light.evaluate(attrs: ["COLOUR": .list([3])]) == .init(symbol: "LIGHTS11", rotation: 135, sector: nil))
        #expect(S57Light.evaluate(attrs: ["COLOUR": .list([4])]).symbol == "LIGHTS12")
        #expect(S57Light.evaluate(attrs: ["COLOUR": .list([1])]).symbol == "LIGHTS13")
        #expect(S57Light.evaluate(attrs: ["COLOUR": .list([11])]).symbol == "LIGHTS13")
        #expect(S57Light.evaluate(attrs: ["COLOUR": .list([5])]).symbol == "LITDEF11")
        #expect(S57Light.evaluate(attrs: [:]).symbol == "LITDEF11")           // 无颜色：洋红默认
    }
    @Test func 双色与航空灯() {
        #expect(S57Light.evaluate(attrs: ["COLOUR": .list([1, 3])]).symbol == "LIGHTS11")
        #expect(S57Light.evaluate(attrs: ["COLOUR": .list([1, 4])]).symbol == "LIGHTS12")
        #expect(S57Light.evaluate(attrs: ["COLOUR": .list([3, 4])]).symbol == "LITDEF11")
        #expect(S57Light.evaluate(attrs: ["CATLIT": .list([8])]).symbol == "LIGHTS82")
        #expect(S57Light.evaluate(attrs: ["CATLIT": .list([9])]).symbol == "LIGHTS81")
    }
    @Test func 扇形灯方位加180并按量程分档() {
        let r = S57Light.evaluate(attrs: ["COLOUR": .list([3]), "SECTR1": .double(10), "SECTR2": .double(100), "VALNMR": .double(12)])
        #expect(r.symbol == nil)
        #expect(r.sector == .init(colour: .red, faint: false, startBearing: 190, sweep: 90, arcRadiusMM: 10))
        let w = S57Light.evaluate(attrs: ["COLOUR": .list([1]), "SECTR1": .double(200), "SECTR2": .double(40), "VALNMR": .double(20)])
        #expect(w.sector == .init(colour: .yellow, faint: false, startBearing: 20, sweep: 200, arcRadiusMM: 15))   // 跨 0° 的扇区
        let far = S57Light.evaluate(attrs: ["COLOUR": .list([4]), "SECTR1": .double(0), "SECTR2": .double(90), "VALNMR": .double(30)])
        #expect(far.sector?.arcRadiusMM == 20 && far.sector?.colour == .green)
    }
    @Test func 全向与模糊扇区() {
        // 张角不足 1° 或恰为 360° 按全向灯画闪光符号
        #expect(S57Light.evaluate(attrs: ["COLOUR": .list([3]), "SECTR1": .double(10), "SECTR2": .double(10.5)]).sector == nil)
        #expect(S57Light.evaluate(attrs: ["COLOUR": .list([3]), "SECTR1": .double(0), "SECTR2": .double(360)]).sector == nil)
        let f = S57Light.evaluate(attrs: ["COLOUR": .list([3]), "SECTR1": .double(10), "SECTR2": .double(100), "LITVIS": .list([7])])
        #expect(f.sector?.faint == true && f.sector?.colour == .faint)
    }
}
