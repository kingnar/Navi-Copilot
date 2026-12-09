import Testing
@testable import S57Kit

@Suite struct SeabedTests {
    @Test func labels() {
        #expect(S57Seabed.label(["NATSUR": .list([4])]) == "S")
        #expect(S57Seabed.label(["NATSUR": .list([4, 1])]) == "S,M")
        #expect(S57Seabed.label(["NATSUR": .list([4]), "NATQUA": .list([1])]) == "fS")
        #expect(S57Seabed.label(["NATSUR": .list([4, 6]), "NATQUA": .list([1, 3])]) == "fS,cG")
        #expect(S57Seabed.label(["NATSUR": .list([4, 6]), "NATQUA": .list([1])]) == "fS,G")
        #expect(S57Seabed.label(["NATSUR": .list([99])]) == nil)
        #expect(S57Seabed.label([:]) == nil)
    }
}
