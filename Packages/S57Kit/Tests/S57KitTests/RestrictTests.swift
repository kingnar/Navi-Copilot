import Testing
@testable import S57Kit

@Suite struct RestrictTests {
    @Test func entryProhibited() {
        let r = S57Restrict.resare02(["RESTRN": .list([7]), "CATREA": .int(1)])
        #expect(r.symbol == "ENTRES61" && r.boundary == "RESARE51")
    }
    @Test func anchoringOnly() {
        let r = S57Restrict.resare02(["RESTRN": .int(1)])
        #expect(r.symbol == "RESTRN51")
    }
    @Test func fishing() {
        let r = S57Restrict.resare02(["RESTRN": .list([3])])
        #expect(r.symbol == "FSHRES51" && r.boundary == "FSHRES51")
    }
    @Test func noRestrn() {
        #expect(S57Restrict.resare02([:]).symbol == "RSRDEF51")
        #expect(S57Restrict.resare02(["CATREA": .int(4)]).symbol == "INFARE51")
        #expect(S57Restrict.resare02(["CATREA": .list([1, 4])]).symbol == "CTYARE71")
    }
}
