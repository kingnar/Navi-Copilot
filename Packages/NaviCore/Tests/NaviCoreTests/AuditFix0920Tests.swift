import Testing
import Foundation
@testable import NaviCore

/// 0.9.20 交叉审核回归测试（#2, #9, #11, #16, #17, #22）。
@Suite struct AuditFix0920Tests {
    @Test func tagBlockNotSplitByLineFramer() {
        var framer = LineFramer()
        let raw = "\\s:r1,c:1700000000*5A\\!AIVDM,1,1,,A,13aEOK?P00PD2wVMdLDRhgvL289?,0*26\r\n"
        let lines = framer.feed(Array(raw.utf8))
        #expect(lines.count == 1)
        if case .success(let s) = NMEA.parse(lines[0]) {
            #expect(s.start == "!" && s.type == "VDM")
        } else {
            Issue.record("Tag Block 完整语句应能正常通过 NMEA.parse")
        }
    }

    @Test func thsRejectsSimulatedModeAndInvalidAngles() throws {
        let sim = NMEA.sentence(body: "HETHS,123.4,S")
        let simParsed = try NMEA.parse(sim).get()
        if case .ths(let t)? = NMEAStandardDecoder.decode(simParsed) {
            #expect(!t.valid)
        } else {
            Issue.record("THS 应成功解码以便判断 valid")
        }
        let auto = NMEA.sentence(body: "HETHS,360.0,A")
        let autoParsed = try NMEA.parse(auto).get()
        if case .ths(let t)? = NMEAStandardDecoder.decode(autoParsed) {
            #expect(t.valid && t.headingTrue == 0)
        } else {
            Issue.record("THS 360.0 A 应合法并归一为 0")
        }

        let badHdt = try NMEA.parse(NMEA.sentence(body: "HEHDT,999.9,T")).get()
        if case .hdt(let h)? = NMEAStandardDecoder.decode(badHdt) {
            #expect(h.headingTrue == nil)
        }
        let nanVtg = try NMEA.parse(NMEA.sentence(body: "GPVTG,nan,T,,M,nan,N,,K,A")).get()
        if case .vtg(let v)? = NMEAStandardDecoder.decode(nanVtg) {
            #expect(!v.valid && v.sogKnots == nil && v.cogTrue == nil)
        }
    }

    @Test func aisLongRangeClampsOutOfRangeCoords() {
        let bad = AISLongRange(mmsi: 123, navStatus: 0, lonRaw: 120_000, latRaw: 60_000, sogKnots: 10, cog: 90)
        #expect(bad.longitude == nil && bad.latitude == nil)
        let ok = AISLongRange(mmsi: 123, navStatus: 0, lonRaw: 60_000, latRaw: 18_000, sogKnots: 10, cog: 90)
        #expect(ok.longitude == 100 && ok.latitude == 30)
    }

    @Test func assemblerEvictsOldestOnlyAndHandlesTimeRewind() throws {
        var a = AISAssembler()
        func s(_ body: String) throws -> NMEASentence { try NMEA.parse(NMEA.sentence(start: "!", body: body)).get() }
        // 先写入最旧的首片（序号 0，t=10），再写 31 个较新首片填满 maxPending=32（序号 1…31）
        _ = try a.accept(s("AIVDM,2,1,0,A,AAAA,0"), at: 10)
        for i in 1...31 { _ = try a.accept(s("AIVDM,2,1,\(i),A,BBBB,0"), at: 11 + Double(i) * 0.1) }
        // 第 33 个首片（序号 99）触发淘汰：只淘汰最旧的序号 0，其余必须保留（回滚为「满额清空」会让下面的断言失败）
        _ = try a.accept(s("AIVDM,2,1,99,A,CCCC,0"), at: 14.5)
        let evicted = try a.accept(s("AIVDM,2,2,0,A,DDDD,0"), at: 14.6)
        #expect(evicted == nil, "最旧残片应已被淘汰，第 2 片不得再拼出整包")
        let survivorEarly = try a.accept(s("AIVDM,2,2,1,A,DDDD,0"), at: 14.7)
        #expect(survivorEarly?.payload == "BBBBDDDD", "次旧残片必须保留")
        let survivorLate = try a.accept(s("AIVDM,2,2,99,A,DDDD,0"), at: 14.8)
        #expect(survivorLate?.payload == "CCCCDDDD")

        // 时间回拨（now < 残片时间）：残片被视为不可信而丢弃，而不是永久驻留
        var b = AISAssembler()
        _ = try b.accept(s("AIVDM,2,1,7,A,EEEE,0"), at: 100)
        let rewound = try b.accept(s("AIVDM,2,2,7,A,FFFF,0"), at: 50)
        #expect(rewound == nil)
    }

    @Test func fusionDoesNotShadowOLSWithEmptyVelocity() throws {
        var f = OwnShipFusion()
        for i in 0..<6 {
            let lat = 31.2000 + Double(i) * 0.0001
            let gga = try NMEA.parse(NMEA.sentence(body: "GPGGA,12000\(i),\(String(format: "%.4f", (lat - 31) * 60 + 3100)),N,12130.0000,E,1,10,0.8,3.0,M,0,M,,")).get()
            if case .gga? = NMEAStandardDecoder.decode(gga) {
                f.ingest(NMEAStandardDecoder.decode(gga)!, source: "plug", at: Double(i))
            }
            let rmcNoSpeed = try NMEA.parse(NMEA.sentence(body: "GPRMC,12000\(i),A,\(String(format: "%.4f", (lat - 31) * 60 + 3100)),N,12130.0000,E,,,081226,,,A")).get()
            if let d = NMEAStandardDecoder.decode(rmcNoSpeed) {
                f.ingest(d, source: "plug", at: Double(i))
            }
        }
        let snap = f.snapshot(at: 5.5)
        #expect(snap.velocity?.fresh == true)
        #expect((snap.velocity?.value.sogKnots ?? 0) > 1.0)
    }

    @Test func profileRejectsInvalidManualDimsAndZeroDraught() {
        let zeroDims = ShipDimensions(toBow: 0, toStern: 0, toPort: 0, toStarboard: 0)
        let r1 = OwnShipProfile.resolve(
            dimsMode: .manual, draughtMode: .manual, antennaMode: .followPositionSource,
            positionOrigin: nil, live: nil, record: nil,
            manualDims: zeroDims, manualDraught: 0.0,
            manualDimsSet: true, manualDraughtSet: true,
            manualPPUOffset: nil, allowDemoDefault: false
        )
        #expect(r1.effectiveDims == nil)
        #expect(r1.draught == nil)
        #expect(!r1.issues.isEmpty)
    }

    @Test func adoptAsOwnRemovesTargetAndKeepsStaticFields() {
        var st = AISTargetStore()
        st.ingest(.staticVoyage(.init(
            mmsi: 412000009, imo: 9123456, callsign: "CALL", shipName: "TEST",
            shipType: 70, toBow: 100, toStern: 50, toPort: 15, toStarboard: 15,
            draughtDecimetres: 114, destination: "NGB"
        )), fromOwnChannel: false, at: 1)
        let adopted = st.adoptAsOwn(mmsi: 412000009)
        #expect(adopted?.callsign == "CALL" && adopted?.imo == 9123456 && adopted?.draughtMetres == 11.4 && adopted?.destination == "NGB")
        #expect(st.targets[412000009] == nil)
    }
}
