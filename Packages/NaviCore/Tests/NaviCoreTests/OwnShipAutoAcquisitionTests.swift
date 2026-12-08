import Foundation
import Testing
@testable import NaviCore

@Suite("PPU 即插即得本船动静态全链路")
struct OwnShipAutoAcquisitionTests {
    private func nmea(_ body: String) -> NMEASentence {
        var xor: UInt8 = 0
        for b in body.utf8 { xor ^= b }
        let line = String(format: "$%@*%02X", body, xor)
        guard case .success(let s) = NMEA.parse(line) else {
            fatalError("invalid NMEA test sentence: \(line)")
        }
        return s
    }

    @Test("IEC 61162-1 查询语句 ECAIQ 校验和精确")
    func queryChecksum() {
        #expect(NMEAQuery.querySSD == "$ECAIQ,SSD*37\r\n")
        #expect(NMEAQuery.queryVSD == "$ECAIQ,VSD*32\r\n")
        if case .success = NMEA.parse(NMEAQuery.querySSD) {} else { Issue.record("SSD 查询未通过 NMEA.parse") }
        if case .success = NMEA.parse(NMEAQuery.queryVSD) {} else { Issue.record("VSD 查询未通过 NMEA.parse") }
    }

    @Test("解码 SSD / VSD 并与延迟到达的 VDO 合并去重影")
    func ssdVsdAndVdmHarvest() {
        let ssdSent = nmea("AISSD,VRAB9,PACIFIC PILOT@@@@@@,180,40,15,17,0,AI")
        let vsdSent = nmea("AIVSD,70,13.4,24,SHANGHAI@@@@@@@@,120000,08,12,0,0")
        guard case .ssd(let ssd) = NMEAStandardDecoder.decode(ssdSent) else {
            Issue.record("SSD 解码失败"); return
        }
        guard case .vsd(let vsd) = NMEAStandardDecoder.decode(vsdSent) else {
            Issue.record("VSD 解码失败"); return
        }
        #expect(ssd.callsign == "VRAB9")
        #expect(ssd.shipName == "PACIFIC PILOT")
        #expect(ssd.dims == ShipDimensions(toBow: 180, toStern: 40, toPort: 15, toStarboard: 17))
        #expect(vsd.draughtMetres == 13.4)
        #expect(vsd.destination == "SHANGHAI")

        // 1. 先收到 SSD/VSD（早于首条 VDO）
        var store = AISTargetStore()
        store.ingest(ssd: ssd, at: 1.0)
        store.ingest(vsd: vsd, at: 1.1)
        #expect(store.effectiveOwnStatic?.name == "PACIFIC PILOT")
        #expect(store.effectiveOwnStatic?.draughtMetres == 13.4)

        // 2. 再有同 MMSI 的 VDM 先入目标库，随后 VDO 到达立即收割且清除重影
        let mmsi = 412345678
        store.ingest(.staticVoyage(.init(mmsi: mmsi, imo: 9300001, callsign: "VRAB9", shipName: "PACIFIC PILOT",
                                         shipType: 70, toBow: 180, toStern: 40, toPort: 15, toStarboard: 17,
                                         draughtDecimetres: 134, destination: "SHANGHAI")),
                     fromOwnChannel: false, at: 2.0)
        #expect(store.targets[mmsi] != nil)

        let vdoPos = AISPosition(type: 1, repeatIndicator: 0, mmsi: mmsi, navStatus: 0, rotRaw: 0,
                                 sogRaw: 50, accuracy: true, lonRaw: 72_800_000, latRaw: 18_700_000,
                                 cogRaw: 900, headingRaw: 90, second: 15)
        store.ingest(.position(vdoPos), fromOwnChannel: true, at: 2.5)
        #expect(store.ownMMSI == mmsi)
        #expect(store.targets[mmsi] == nil)
        #expect(store.ownStatic?.dims == ShipDimensions(toBow: 180, toStern: 40, toPort: 15, toStarboard: 17))
        #expect(store.ownStatic?.draughtMetres == 13.4)
    }

    @Test("解码 GNS (RTK)、HDM、DPT、DBT、MWV、RSA")
    func extendedDynamicSentences() {
        guard case .gns(let gns) = NMEAStandardDecoder.decode(nmea("GNGNS,041230.00,3113.8000,N,12129.4000,E,RRNN,18,0.6,12.5,0.0,,")) else {
            Issue.record("GNS 解码失败"); return
        }
        #expect(gns.valid)
        #expect(gns.qualityText == "RTK 固定")
        #expect(gns.satellites == 18)

        guard case .hdm(let hdm) = NMEAStandardDecoder.decode(nmea("HCHDM,120.5,M")) else {
            Issue.record("HDM 解码失败"); return
        }
        #expect(hdm.headingTrue(variation: -5.5) == 115.0)
        #expect(hdm.headingTrue(variation: nil) == nil)

        guard case .dpt(let dpt) = NMEAStandardDecoder.decode(nmea("SDDPT,14.2,-1.5")) else {
            Issue.record("DPT 解码失败"); return
        }
        #expect(dpt.depthMeters == 14.2 && dpt.offsetMeters == -1.5)

        guard case .dbt(let dbt) = NMEAStandardDecoder.decode(nmea("SDDBT,42.0,f,12.8,M,7.0,F")) else {
            Issue.record("DBT 解码失败"); return
        }
        #expect(dbt.depthMeters == 12.8)

        guard case .mwv(let mwv) = NMEAStandardDecoder.decode(nmea("WIMWV,045.0,R,10.0,M,A")) else {
            Issue.record("MWV 解码失败"); return
        }
        #expect(mwv.valid && !mwv.isTrue && abs((mwv.speedKnots ?? 0) - 19.4384) < 0.01)

        guard case .rsa(let rsa) = NMEAStandardDecoder.decode(nmea("YXRSA,-12.5,A,,V")) else {
            Issue.record("RSA 解码失败"); return
        }
        #expect(rsa.starboardOrSingleDeg == -12.5 && rsa.portDeg == nil)
    }

    @Test("AIS Type 19 扩展 Class B 动静态解码")
    func aisType19Decoding() {
        var b = [Int]()
        func push(_ v: Int, _ width: Int) {
            for i in stride(from: width - 1, through: 0, by: -1) { b.append((v >> i) & 1) }
        }
        func pushSigned(_ v: Int, _ width: Int) {
            let mask = (1 << width) - 1
            push(v & mask, width)
        }
        func pushText(_ s: String, chars: Int) {
            let padded = s.padding(toLength: chars, withPad: "@", startingAt: 0)
            for ch in padded.utf8.prefix(chars) {
                let code: Int = switch ch {
                case 64...95: Int(ch) - 64
                case 32...63: Int(ch)
                default: 32
                }
                push(code, 6)
            }
        }

        push(19, 6)                 // type
        push(0, 2)                  // repeat
        push(412000999, 30)         // mmsi
        push(0, 8)                  // spare
        push(85, 10)                // sog 8.5 kn
        push(1, 1)                  // accuracy
        pushSigned(Int((121.5 * 600_000).rounded()), 28)
        pushSigned(Int((31.2 * 600_000).rounded()), 27)
        push(1800, 12)              // cog 180.0
        push(182, 9)                // hdg 182
        push(22, 6)                 // sec
        push(0, 4)                  // regional
        pushText("HARBOUR TUG 9", chars: 20)
        push(52, 8)                 // shipType tug
        push(12, 9)                 // toBow
        push(24, 9)                 // toStern
        push(5, 6)                  // toPort
        push(6, 6)                  // toStarboard
        push(0, 17)                 // rest

        var payload = ""
        for idx in stride(from: 0, to: b.count, by: 6) {
            var val = 0
            for j in 0..<6 where idx + j < b.count {
                val = (val << 1) | b[idx + j]
            }
            let ascii = val < 40 ? val + 48 : val + 56
            payload.append(Character(UnicodeScalar(ascii)!))
        }
        let bits = AISBits(payload: payload, fillBits: 0)!
        guard case .classBExtended(let ext)? = AISDecoder.decode(bits) else {
            Issue.record("Type 19 解码失败"); return
        }
        #expect(ext.position.mmsi == 412000999)
        #expect(ext.shipName == "HARBOUR TUG 9")
        #expect(ext.shipType == 52)
        #expect(ext.toBow == 12 && ext.toStern == 24 && ext.toPort == 5 && ext.toStarboard == 6)
    }

    @Test("实船尺寸安全门与分项回退 + 仅改 PPU 天线偏移")
    func profileSafetyGateAndSplitModes() {
        let manual = ShipDimensions(toBow: 120, toStern: 70, toPort: 16, toStarboard: 16)
        // 实船无 AIS 且未手填：effectiveDims 必须为 nil（禁用 190m 演示尺寸）
        let unsafeReal = OwnShipProfile.resolve(
            dimsMode: .auto, draughtMode: .auto, antennaMode: .followPositionSource,
            positionOrigin: .gnss, live: nil, record: nil,
            manualDims: manual, manualDraught: 10,
            manualDimsSet: false, manualDraughtSet: false,
            manualPPUOffset: nil, allowDemoDefault: false
        )
        #expect(unsafeReal.effectiveDims == nil)

        // 演示模式下允许默认尺寸
        let demo = OwnShipProfile.resolve(
            dimsMode: .auto, draughtMode: .auto, antennaMode: .followPositionSource,
            positionOrigin: .gnss, live: nil, record: nil,
            manualDims: manual, manualDraught: 10,
            manualDimsSet: false, manualDraughtSet: false,
            manualPPUOffset: nil, allowDemoDefault: true
        )
        #expect(demo.effectiveDims == manual)

        // 船长×船宽自动取 AIS (300x48)，仅手填 PPU 位置 (距首 260, 距左舷 40)
        let aisLive = OwnStatic(mmsi: 123456789, name: "M/V TEST",
                                dims: ShipDimensions(toBow: 220, toStern: 80, toPort: 24, toStarboard: 24),
                                draughtMetres: 14.5, updatedAt: 10)
        let split = OwnShipProfile.resolve(
            dimsMode: .auto, draughtMode: .auto, antennaMode: .manualPPUOffset,
            positionOrigin: .gnss, live: aisLive, record: nil,
            manualDims: manual, manualDraught: 10,
            manualDimsSet: true, manualDraughtSet: true,
            manualPPUOffset: (toBow: 260, toPort: 40), allowDemoDefault: false
        )
        #expect(split.effectiveDims == ShipDimensions(toBow: 260, toStern: 40, toPort: 40, toStarboard: 8))
        #expect(split.dimsSource == .ais)
        #expect(split.antennaSource == .manual)
        #expect(split.draught == 14.5 && split.draughtSource == .ais)
    }

    @Test("双天线体轴偏移反推（多航向精度验证）")
    func dualAntennaBodyAxisEstimation() {
        let aisDims = ShipDimensions(toBow: 200, toStern: 50, toPort: 20, toStarboard: 20)
        // 假设船首向 090°（朝正东），PPU 放在 AIS 天线前方 +30m（东）、右舷 +10m（南）
        let aisPos = Position(latitude: 31.0, longitude: 121.0)
        let rad = Double.pi / 180
        let earthR = 6_371_000.0
        let dLat = -10.0 / (rad * earthR)                     // 向南 10m = 右舷 +10m
        let dLon = 30.0 / (rad * earthR * cos(31.0 * rad))    // 向东 30m = 船首 +30m
        let gnssPos = Position(latitude: aisPos.latitude + dLat, longitude: aisPos.longitude + dLon)

        var est = DualAntennaEstimator()
        var out: DualAntennaEstimator.Estimate?
        for _ in 0..<6 {
            out = est.add(gnss: gnssPos, ais: aisPos, headingDeg: 90, aisDims: aisDims, sogKnots: 5, rotDegPerMin: 0.2)
        }
        guard let res = out else { Issue.record("未收敛双天线估计"); return }
        #expect(abs(res.deltaForwardMeters - 30.0) < 0.2)
        #expect(abs(res.deltaStarboardMeters - 10.0) < 0.2)
        #expect(abs(res.estimatedPPUDims.toBow - 170.0) < 0.2)
        #expect(abs(res.estimatedPPUDims.toPort - 30.0) < 0.2)
    }

    @Test("OwnShipFusion 航向安装偏置与屏蔽坏 AIS 艏向/ROT")
    func fusionOffsetAndBadAISMasking() {
        var cfg = FusionConfig()
        cfg.nmeaHeadingOffsetDeg = 90
        cfg.ignoreOwnAISHeading = true
        cfg.ignoreOwnAISROT = true
        var f = OwnShipFusion(config: cfg)

        // 坏 AIS 发出卡死的 0° 艏向与虚假 ROT，必须被屏蔽
        let badAIS = AISPosition(type: 1, repeatIndicator: 0, mmsi: 1, navStatus: 0, rotRaw: 40,
                                 sogRaw: 50, accuracy: true, lonRaw: 72_800_000, latRaw: 18_700_000,
                                 cogRaw: 900, headingRaw: 0, second: 5)
        f.ingest(ownAIS: badAIS, source: "VDO", at: 0)
        #expect(f.snapshot(at: 1).heading == nil)
        #expect(f.snapshot(at: 1).rot == nil)

        // PPU 原始艏向 10° + 安装偏置 90° = 100°
        f.ingest(.hdt(.init(headingTrue: 10)), source: "PPU", at: 1)
        let h = f.snapshot(at: 1.5).heading
        #expect(h?.origin == .nmeaHeading && abs((h?.value ?? 0) - 100) < 0.1)
    }

    @Test("OwnShipDatabase 编解码与 OwnVesselFinder 靠泊低速匹配")
    func databaseAndMooredFinder() throws {
        var db = OwnShipDatabase()
        let st = OwnStatic(mmsi: 413000111, name: "EVER TEST", dims: ShipDimensions(toBow: 250, toStern: 50, toPort: 22, toStarboard: 22),
                           draughtMetres: 13.8, updatedAt: 100)
        db.upsertAIS(st, unixNow: 1000)
        db.setPPUOffset(ShipDimensions(toBow: 270, toStern: 30, toPort: 38, toStarboard: 6), for: 413000111)
        let data = try db.encodeJSON()
        let decoded = try OwnShipDatabase.decodeJSON(data)
        #expect(decoded.record(for: 413000111)?.aisStatic.name == "EVER TEST")
        #expect(decoded.record(for: 413000111)?.customPPUOffset?.toBow == 270)

        // 靠泊低速无陀螺艏向时，60m 内唯一商船可识别
        let t = AISTarget(mmsi: 413000111, name: "EVER TEST", shipType: 70,
                          dims: ShipDimensions(toBow: 250, toStern: 50, toPort: 22, toStarboard: 22),
                          lat: 31.2002, lon: 121.5002, sogKnots: 0.0, cogDeg: 90, headingDeg: 90, lastSeen: 10)
        let found = OwnVesselFinder.candidate(ownLat: 31.2, ownLon: 121.5, ownHeadingDeg: nil,
                                              ownSogKnots: 0.0, ownCogDeg: nil, targets: [t], now: 12)
        #expect(found?.mmsi == 413000111)
    }
}

@Suite("S2-13：effectiveDims 的参考点随位置源变化")
struct EffectiveDimsReferenceTests {
    @Test func referencePointFollowsPositionOrigin() {
        let ais = OwnStatic(mmsi: 1, name: "T", dims: ShipDimensions(toBow: 220, toStern: 80, toPort: 24, toStarboard: 24),
                            draughtMetres: 10, updatedAt: 1)
        func resolve(_ o: Origin) -> ShipDimensions? {
            OwnShipProfile.resolve(dimsMode: .auto, draughtMode: .auto, antennaMode: .manualPPUOffset,
                                   positionOrigin: o, live: ais, record: nil,
                                   manualDims: ShipDimensions(toBow: 1, toStern: 1, toPort: 1, toStarboard: 1), manualDraught: 10,
                                   manualDimsSet: false, manualDraughtSet: false,
                                   manualPPUOffset: (toBow: 260, toPort: 40), allowDemoDefault: false).effectiveDims
        }
        // 位置来自 VDO：参考点 = AIS 天线（原 A/B/C/D）；来自 GNSS：参考点 = 手填 PPU 位置
        #expect(resolve(.ownAIS) == ShipDimensions(toBow: 220, toStern: 80, toPort: 24, toStarboard: 24))
        #expect(resolve(.gnss) == ShipDimensions(toBow: 260, toStern: 40, toPort: 40, toStarboard: 8))
    }
}
