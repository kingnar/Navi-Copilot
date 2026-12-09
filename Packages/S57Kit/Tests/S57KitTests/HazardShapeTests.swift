import Testing
@testable import S57Kit

@Suite struct HazardShapeTests {
    func shape(_ csp: String, _ a: [String: S57Attr], area: Bool) -> S57Hazard.ShapeResult? {
        S57Hazard.evaluateShape(csp: csp, attrs: a, isArea: area)
    }

    @Test func obstructionLine() throws {
        let shallow = try #require(shape("OBSTRN04", ["VALSOU": .double(5)], area: false))
        #expect(shallow.line?.pattern == "DOTT" && shallow.valueLabel == 5)
        let deep = try #require(shape("OBSTRN04", ["VALSOU": .double(25)], area: false))
        #expect(deep.line?.pattern == "DASH" && deep.valueLabel == nil)
        let low = try #require(shape("OBSTRN04", ["QUAPOS": .int(4)], area: false))
        #expect(low.line == nil && low.lowAccuracyLine == "LOWACC31")
    }

    @Test func obstructionArea() throws {
        let known = try #require(shape("OBSTRN04", ["VALSOU": .double(3.2)], area: true))
        #expect(known.areaColour == nil && known.line?.pattern == "DOTT" && known.valueLabel == 3.2)
        let dry = try #require(shape("OBSTRN04", ["WATLEV": .int(1)], area: true))
        #expect(dry.areaColour == "CHBRN" && dry.line?.pattern == "SOLD" && dry.line?.colour == "CSTLN")
        let uncov = try #require(shape("OBSTRN04", ["WATLEV": .int(4)], area: true))
        #expect(uncov.areaColour == "DEPIT" && uncov.line?.pattern == "DASH")
        let foul = try #require(shape("OBSTRN04", ["WATLEV": .int(3), "CATOBS": .int(6)], area: true))
        #expect(foul.areaPattern == "FOULAR01")
        let dflt = try #require(shape("OBSTRN04", [:], area: true))
        #expect(dflt.areaColour == "DEPVS" && dflt.line?.pattern == "DOTT" && dflt.isolatedCandidate)
    }

    @Test func wreckShape() throws {
        let area = try #require(shape("WRECKS02", [:], area: true))
        #expect(area.areaColour == "DEPVS" && area.line?.colour == "CSTLN" && area.line?.pattern == "DOTT")
        let low = try #require(shape("WRECKS02", ["QUAPOS": .int(3)], area: false))
        #expect(low.lowAccuracyLine == "LOWACC41")
        let known = try #require(shape("WRECKS02", ["VALSOU": .double(12)], area: false))
        #expect(known.line?.colour == "CHBLK" && known.valueLabel == 12)
        #expect(shape("SLCONS03", [:], area: true) == nil)
    }
}
