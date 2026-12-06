import Testing
import Foundation
@testable import NaviCore

private func parse(_ s: String) throws -> NMEASentence { try NMEA.parse(s).get() }

@Suite struct NMEAFramingTests {
    @Test func splitsOnCRLFAndStickySentences() {
        var f = LineFramer()
        let lines = f.feed(Array("$GPGGA,1*00\r\n$GPRMC,2*00$GPVTG,3*00\n!AIVDM,4*00".utf8))
        #expect(lines == ["$GPGGA,1*00", "$GPRMC,2*00", "$GPVTG,3*00"])
        #expect(f.flush() == "!AIVDM,4*00")
    }

    @Test func partialLineWaitsForNextChunk() {
        var f = LineFramer()
        #expect(f.feed(Array("$GPHDT,90.0,".utf8)).isEmpty)
        #expect(f.feed(Array("T*00\r\n".utf8)) == ["$GPHDT,90.0,T*00"])
    }

    @Test func overlongGarbageIsDroppedAndCounted() {
        var f = LineFramer()
        _ = f.feed(Array(repeating: UInt8(ascii: "x"), count: 3000))
        #expect(f.droppedOverlong >= 2)
    }
}

@Suite struct NMEAChecksumTests {
    @Test func acceptsValidAndRejectsCorrupt() throws {
        let good = NMEA.sentence(body: "GPHDT,123.4,T")
        let s = try parse(good)
        #expect(s.talker == "GP" && s.type == "HDT" && s.fields == ["123.4", "T"])
        let bad = String(good.dropLast(2)) + (good.hasSuffix("00") ? "01" : "00")
        if case .failure(.checksumMismatch) = NMEA.parse(bad) {} else { Issue.record("应判校验和错误") }
        if case .failure(.missingChecksum) = NMEA.parse("$GPHDT,1,T") {} else { Issue.record("应判缺校验和") }
    }

    @Test func proprietaryAndTagBlock() throws {
        let p = try parse(NMEA.sentence(body: "PKSNTEK,1,2"))
        #expect(p.isProprietary && p.type == "KSNTEK" && p.fields == ["1", "2"])
        let tb = try parse("\\c:1234*00\\" + NMEA.sentence(body: "GPHDT,10.0,T"))
        #expect(tb.type == "HDT")
    }
}

@Suite struct StandardSentenceTests {
    private func decode(_ body: String) throws -> NMEAData? {
        NMEAStandardDecoder.decode(try parse(NMEA.sentence(body: body)))
    }

    @Test func ggaValidAndInvalid() throws {
        guard case .gga(let g)? = try decode("GPGGA,123519,3112.0000,N,12130.0000,E,1,08,0.9,5.0,M,0.0,M,,") else {
            Issue.record("GGA 未解出"); return
        }
        #expect(g.valid)
        #expect(abs(g.latitude! - 31.2) < 1e-9 && abs(g.longitude! - 121.5) < 1e-9)
        guard case .gga(let bad)? = try decode("GPGGA,123519,,,,,0,00,,,M,,M,,") else { Issue.record("GGA 未解出"); return }
        #expect(!bad.valid && bad.latitude == nil)
    }

    @Test func rmcStatusVIsInvalidAndSouthWestSigned() throws {
        guard case .rmc(let v)? = try decode("GPRMC,123519,V,3112.0,N,12130.0,E,0.0,0.0,061226,,,N") else {
            Issue.record("RMC 未解出"); return
        }
        #expect(!v.valid)
        guard case .rmc(let sw)? = try decode("GPRMC,123519,A,3330.0,S,15100.0,W,5.5,90.0,061226,2.0,W,A") else {
            Issue.record("RMC 未解出"); return
        }
        #expect(sw.valid && sw.latitude! < 0 && sw.longitude! < 0)
        #expect(sw.magneticVariation == -2.0)
    }

    @Test func vtgModeNIsInvalid() throws {
        guard case .vtg(let v)? = try decode("GPVTG,10.0,T,,M,0.0,N,0.0,K,N") else { Issue.record("VTG 未解出"); return }
        #expect(!v.valid)
    }

    @Test func hdtRotThs() throws {
        guard case .hdt(let h)? = try decode("HEHDT,271.5,T") else { Issue.record("HDT"); return }
        #expect(h.headingTrue == 271.5)
        guard case .rot(let r)? = try decode("TIROT,-12.5,A") else { Issue.record("ROT"); return }
        #expect(r.valid && r.degPerMin == -12.5)
        guard case .rot(let rv)? = try decode("TIROT,,V") else { Issue.record("ROT"); return }
        #expect(!rv.valid && rv.degPerMin == nil)
        guard case .ths(let t)? = try decode("GPTHS,45.0,V") else { Issue.record("THS"); return }
        #expect(!t.valid)
    }

    @Test func latLonRejectsBadMinutesAndHemisphere() {
        #expect(NMEAStandardDecoder.coord("3161.0", "N", degDigits: 2) == nil)
        #expect(NMEAStandardDecoder.coord("3112.0", "X", degDigits: 2) == nil)
        #expect(NMEAStandardDecoder.coord("", "N", degDigits: 2) == nil)
    }
}
