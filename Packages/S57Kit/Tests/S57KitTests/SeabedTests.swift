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

@Suite struct SoundingFlagTests {
    @Test func flags() {
        #expect(S57GeoJSON.soundingFlags([:], depth: 5) == "")
        #expect(S57GeoJSON.soundingFlags(["TECSOU": .list([6])], depth: 5) == "s")
        #expect(S57GeoJSON.soundingFlags(["QUASOU": .list([3])], depth: 5) == "q")
        #expect(S57GeoJSON.soundingFlags(["QUAPOS": .int(4)], depth: 5) == "q")
        #expect(S57GeoJSON.soundingFlags(["QUASOU": .list([1])], depth: 5) == "")
        #expect(S57GeoJSON.soundingFlags([:], depth: -1.2) == "u")
        #expect(S57GeoJSON.soundingFlags(["TECSOU": .list([6]), "STATUS": .list([18])], depth: -0.5) == "squ")
        #expect(S57GeoJSON.soundingFlags([:], depth: -0.02) == "")
    }
}
