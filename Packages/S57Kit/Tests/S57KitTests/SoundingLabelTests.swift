import Testing
@testable import S57Kit

@Suite struct SoundingLabelTests {
    @Test func digitRules() {
        #expect(S57GeoJSON.soundingLabel(5.4) == "5.4")
        #expect(S57GeoJSON.soundingLabel(12.0) == "12", "整数不带小数点")
        #expect(S57GeoJSON.soundingLabel(12.4000000001) == "12.4", "浮点误差不得变成 12.3")
        #expect(S57GeoJSON.soundingLabel(30.9) == "30.9")
        #expect(S57GeoJSON.soundingLabel(31.0) == "31")
        #expect(S57GeoJSON.soundingLabel(35.7) == "35", "≥31 m 截断，不能向深四舍五入")
        #expect(S57GeoJSON.soundingLabel(99.9) == "99")
        #expect(S57GeoJSON.soundingLabel(1234.5) == "1234")
        #expect(S57GeoJSON.soundingLabel(-1.2) == "-1.2")
        #expect(S57GeoJSON.soundingLabel(-0.04) == "0", "−0 不显示负号")
        #expect(S57GeoJSON.soundingLabel(0) == "0")
    }

    @Test func parts() {
        #expect(S57GeoJSON.soundingParts(19.2) == ("19", "2"))
        #expect(S57GeoJSON.soundingParts(7.0) == ("7", ""))
        #expect(S57GeoJSON.soundingParts(35.7) == ("35", ""))
        #expect(S57GeoJSON.soundingParts(-0.4) == ("-0", "4"))
    }
}
