import Testing
import Foundation
@testable import NaviCore

/// 第三方黄金样本：gpsd 项目（BSD-2-Clause）的 AIS 日志及其期望 JSON。
/// 期望值来自 gpsd，不依赖本项目的任何编码器。样本说明见 docs/testdata/README.md。
private let gpsdDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/testdata/gpsd")

private struct GoldenResult { var compared = 0; var mismatches: [String] = []; var typesSeen: Set<Int> = [] }

private func runGolden(_ file: String) throws -> GoldenResult {
    let text = try String(contentsOf: gpsdDir.appendingPathComponent(file), encoding: .utf8)
    var assembler = AISAssembler()
    var last: AISMessage?
    var classB: [Int: [String: Any]] = [:]   // gpsd 把 24 的 A/B 两部分合并输出
    var result = GoldenResult()

    for line in text.split(whereSeparator: \.isNewline).map(String.init) {
        if line.hasPrefix("!") {
            guard case .success(let s) = NMEA.parse(line), let pkt = assembler.accept(s),
                  let bits = AISBits(payload: pkt.payload, fillBits: pkt.fillBits) else { continue }
            last = AISDecoder.decode(bits)
            if case .classBStatic(let b)? = last {
                var d = classB[b.mmsi] ?? [:]
                if let v = b.shipName { d["shipname"] = v }
                if let v = b.shipType { d["shiptype"] = v }
                if let v = b.callsign { d["callsign"] = v }
                if let v = b.toBow { d["to_bow"] = v }
                if let v = b.toStern { d["to_stern"] = v }
                if let v = b.toPort { d["to_port"] = v }
                if let v = b.toStarboard { d["to_starboard"] = v }
                classB[b.mmsi] = d
            }
        } else if line.hasPrefix("{"),
                  let obj = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  obj["class"] as? String == "AIS", let type = obj["type"] as? Int,
                  [1, 2, 3, 5, 18, 24, 27].contains(type) {
            func check(_ key: String, _ actual: Any?) {
                guard let exp = obj[key] else { return }
                result.compared += 1
                let ok: Bool
                if let e = exp as? Int, let a = actual as? Int { ok = e == a }
                else if let e = exp as? String, let a = actual as? String { ok = e == a }
                else if let e = exp as? Bool, let a = actual as? Bool { ok = e == a }
                else { ok = false }
                if !ok { result.mismatches.append("type \(type) mmsi \(obj["mmsi"] ?? "?") \(key): 期望 \(exp) 实际 \(String(describing: actual))") }
            }
            result.typesSeen.insert(type)
            guard let msg = last else { result.mismatches.append("type \(type) 无对应解码结果"); continue }
            check("mmsi", msg.mmsi)
            switch (type, msg) {
            case (1...3, .position(let m)), (18, .position(let m)):
                check("lon", m.lonRaw); check("lat", m.latRaw); check("speed", m.sogRaw)
                check("course", m.cogRaw); check("heading", m.headingRaw); check("second", m.second)
                check("accuracy", m.accuracy)
                if type != 18 { check("status", m.navStatus); check("turn", m.rotRaw) }
            case (5, .staticVoyage(let m)):
                check("imo", m.imo); check("callsign", m.callsign); check("shipname", m.shipName)
                check("shiptype", m.shipType); check("to_bow", m.toBow); check("to_stern", m.toStern)
                check("to_port", m.toPort); check("to_starboard", m.toStarboard)
                check("draught", m.draughtDecimetres); check("destination", m.destination)
            case (24, _):
                let d = classB[obj["mmsi"] as? Int ?? -1] ?? [:]
                for k in ["shipname", "shiptype", "callsign", "to_bow", "to_stern", "to_port", "to_starboard"] { check(k, d[k]) }
            case (27, .longRange(let m)):
                check("lon", m.lonRaw); check("lat", m.latRaw); check("speed", m.sogKnots)
                check("course", m.cog); check("status", m.navStatus)
            default:
                result.mismatches.append("type \(type) 解码结果类型不符：\(String(describing: msg))")
            }
        }
    }
    return result
}

@Suite struct AISGoldenTests {
    @Test func gpsdClassBAndLongRange() throws {
        let r = try runGolden("ais-18-27.log.chk")
        #expect(r.mismatches.isEmpty, "\(r.mismatches.prefix(5))")
        #expect(r.typesSeen.isSuperset(of: [18, 27]))
        #expect(r.compared > 400)
    }

    @Test func gpsdMixedNMEALog() throws {
        let r = try runGolden("ais-nmea.log.chk")
        #expect(r.mismatches.isEmpty, "\(r.mismatches.prefix(5))")
        #expect(r.typesSeen.isSuperset(of: [1, 3, 5, 24]))
        #expect(r.compared > 1000)
    }
}

@Suite struct AISUnitTests {
    @Test func rotDecodingRules() {
        func pos(_ rot: Int) -> AISPosition {
            AISPosition(type: 1, repeatIndicator: 0, mmsi: 1, navStatus: 0, rotRaw: rot, sogRaw: 0, accuracy: false,
                        lonRaw: 0, latRaw: 0, cogRaw: 0, headingRaw: 0, second: 0)
        }
        #expect(abs(pos(10).rotDegPerMin! - (10 / 4.733) * (10 / 4.733)) < 1e-9)
        #expect(pos(-10).rotDegPerMin! < 0)
        #expect(pos(0).rotDegPerMin == 0)
        #expect(pos(127).rotDegPerMin == nil && pos(127).rotState == .fastTurnUnquantified(rightTurn: true))
        #expect(pos(-127).rotState == .fastTurnUnquantified(rightTurn: false))
        #expect(pos(-128).rotDegPerMin == nil && pos(-128).rotState == .unavailable)
    }

    @Test func unavailableValuesAreNil() {
        let p = AISPosition(type: 1, repeatIndicator: 0, mmsi: 1, navStatus: 15, rotRaw: -128, sogRaw: 1023,
                            accuracy: false, lonRaw: 108_600_000, latRaw: 54_600_000, cogRaw: 3600,
                            headingRaw: 511, second: 60)
        #expect(p.longitude == nil && p.latitude == nil && p.sogKnots == nil && p.cog == nil && p.heading == nil)
    }

    @Test func assemblerHandlesMultipartAndRejectsOutOfOrder() throws {
        var a = AISAssembler()
        func s(_ body: String) throws -> NMEASentence { try NMEA.parse(NMEA.sentence(start: "!", body: body)).get() }
        #expect(try a.accept(s("AIVDM,2,1,3,B,AAAA,0")) == nil)
        let pkt = try a.accept(s("AIVDM,2,2,3,B,BBBB,2"))
        #expect(pkt?.payload == "AAAABBBB" && pkt?.fillBits == 2)
        #expect(try a.accept(s("AIVDM,2,2,5,B,CCCC,0")) == nil)   // 缺第 1 片
        #expect(a.discarded == 1)
    }

    @Test func bitsRejectIllegalPayload() {
        #expect(AISBits(payload: "ab~", fillBits: 0) == nil && AISBits(payload: "aXb", fillBits: 0) == nil && AISBits(payload: "0Waw`", fillBits: 0) != nil)
        #expect(AISBits(payload: "15M67", fillBits: 6) == nil)
    }
}
