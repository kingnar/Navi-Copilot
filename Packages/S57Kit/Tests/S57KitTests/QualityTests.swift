import Testing
@testable import S57Kit

@Suite struct QualityTests {
    @Test func 定位质量符号() {
        #expect(S57Quality.pointSymbol(attrs: [:]) == nil)
        #expect(S57Quality.pointSymbol(attrs: ["QUAPOS": .int(1)]) == nil)
        #expect(S57Quality.pointSymbol(attrs: ["QUAPOS": .int(10)]) == nil)
        #expect(S57Quality.pointSymbol(attrs: ["QUAPOS": .int(4)]) == "QUAPOS01")
        #expect(S57Quality.pointSymbol(attrs: ["QUAPOS": .int(5)]) == "QUAPOS02")
        #expect(S57Quality.pointSymbol(attrs: ["QUAPOS": .int(7)]) == "QUAPOS03")
        #expect(S57Quality.pointSymbol(attrs: ["QUAPOS": .int(8)]) == "QUAPOS03")
        #expect(S57Quality.pointSymbol(attrs: ["QUAPOS": .int(2)]) == "LOWACC01")
    }
}
