import Testing
@testable import NaviCore

/// 本船静态报告（VDO 类型 5 / 24）合并：尺寸、吃水、名称，且不污染目标列表。
@Suite("本船静态信息")
struct OwnStaticTests {
    private func type5(mmsi: Int, draught: Int, bow: Int = 200, stern: Int = 50, port: Int = 15, stbd: Int = 17) -> AISMessage {
        .staticVoyage(.init(mmsi: mmsi, imo: 9_000_001, callsign: "BXYZ", shipName: "TEST VESSEL", shipType: 70,
                            toBow: bow, toStern: stern, toPort: port, toStarboard: stbd,
                            draughtDecimetres: draught, destination: "SHANGHAI"))
    }

    @Test("VDO 类型 5 → 尺寸 / 吃水 / 名称，且不进目标列表")
    func fromVDO() {
        var s = AISTargetStore()
        s.ingest(type5(mmsi: 413_000_001, draught: 105), fromOwnChannel: true, at: 0)
        let o = s.ownStatic
        #expect(o?.mmsi == 413_000_001)
        #expect(o?.name == "TEST VESSEL")
        #expect(o?.dims?.toBow == 200 && o?.dims?.toStern == 50)
        #expect(o?.dims?.toPort == 15 && o?.dims?.toStarboard == 17)
        #expect(o?.draughtMetres == 10.5)
        #expect(s.targets.isEmpty)
    }

    @Test("吃水 0 = 未录入；尺寸全 0 不覆盖已有尺寸")
    func unavailable() {
        var s = AISTargetStore()
        s.ingest(type5(mmsi: 5, draught: 80), fromOwnChannel: true, at: 0)
        s.ingest(type5(mmsi: 5, draught: 0, bow: 0, stern: 0, port: 0, stbd: 0), fromOwnChannel: true, at: 10)
        #expect(s.ownStatic?.draughtMetres == nil)
        #expect(s.ownStatic?.dims?.toBow == 200)
    }

    @Test("签名随吃水变化；他船静态报告不进本船")
    func signatureAndOthers() {
        var s = AISTargetStore()
        s.ingest(type5(mmsi: 5, draught: 80), fromOwnChannel: true, at: 0)
        let a = s.ownStatic?.signature
        s.ingest(type5(mmsi: 5, draught: 90), fromOwnChannel: true, at: 10)
        #expect(a != s.ownStatic?.signature)
        s.ingest(type5(mmsi: 99, draught: 40), at: 20)   // VDM 他船
        #expect(s.ownStatic?.mmsi == 5)
        #expect(s.targets[99]?.name == "TEST VESSEL")
    }

    @Test("类型 24 的 A/B 两部分合并")
    func classB() {
        var s = AISTargetStore()
        s.ingest(.classBStatic(.init(mmsi: 7, part: 0, shipName: "SMALL")), fromOwnChannel: true, at: 0)
        s.ingest(.classBStatic(.init(mmsi: 7, part: 1, shipType: 37, callsign: "AB1", toBow: 8, toStern: 4, toPort: 2, toStarboard: 2)), fromOwnChannel: true, at: 1)
        #expect(s.ownStatic?.name == "SMALL")
        #expect(s.ownStatic?.dims?.toBow == 8)
    }
}

/// 端到端（仅自洽，非独立判据）：发生器编出的两片 VDO 经组包 / 解码 / 目标库得到本船静态。
@Suite("本船静态：发生器端到端")
struct OwnStaticEndToEndTests {
    @Test("两片 VDO 类型 5 → 组包 → OwnStatic")
    func twoFragments() {
        var asm = AISAssembler(); var store = AISTargetStore()
        for line in ScenarioSentences.vdoStatic() {
            guard case .success(let s) = NMEA.parse(line), let pkt = asm.accept(s),
                  let bits = AISBits(payload: pkt.payload, fillBits: pkt.fillBits), let msg = AISDecoder.decode(bits) else { continue }
            store.ingest(msg, fromOwnChannel: pkt.isOwnShip, at: 0)
        }
        #expect(store.ownStatic?.name == "DEMO VESSEL")
        #expect(store.ownStatic?.dims?.toBow == 150)
        #expect(store.ownStatic?.draughtMetres == 10.5)
        #expect(store.ownStatic?.destination == "SHANGHAI")
    }
}
