import Testing
import Foundation
@testable import NaviCore

@Suite struct SimTests {
    @Test func aisEncoderRoundTripsThroughDecoder() throws {
        let p = AISEncoder.position(mmsi: 412000001, lat: 31.2, lon: 121.5, sogKn: 0.4, cog: 70.5, heading: 12,
                                    rotAIS: AISEncoder.rotAIS(degPerMin: 4), second: 33)
        let line = AISEncoder.sentence(payload: p.payload, fill: p.fill)
        let s = try NMEA.parse(line).get()
        var asm = AISAssembler()
        let maybe = asm.accept(s)
        let pkt = try #require(maybe)
        #expect(pkt.isOwnShip)
        guard case .position(let m)? = AISDecoder.decode(try #require(AISBits(payload: pkt.payload, fillBits: pkt.fillBits))) else {
            Issue.record("解码失败"); return
        }
        #expect(m.mmsi == 412000001 && m.heading == 12 && m.second == 33)
        #expect(abs(m.latitude! - 31.2) < 1e-5 && abs(m.longitude! - 121.5) < 1e-5)
        #expect(abs(m.sogKnots! - 0.4) < 1e-9 && abs(m.cog! - 70.5) < 1e-9)
        // ROT_AIS 是非线性量化：4°/min 编码后回读应在 ±0.5°/min 内
        #expect(abs(m.rotDegPerMin! - 4) < 0.5, "rot=\(m.rotDegPerMin!)")
    }

    @Test func rotAISEdges() {
        #expect(AISEncoder.rotAIS(degPerMin: nil) == -128)
        #expect(AISEncoder.rotAIS(degPerMin: 0) == 0)
        #expect(AISEncoder.rotAIS(degPerMin: 1000) == 126)
        #expect(AISEncoder.rotAIS(degPerMin: -1000) == -126)
    }

    @Test func berthingScenarioTruth() {
        let a = Scenario.berthing.truth(at: 0), b = Scenario.berthing.truth(at: 100)
        #expect(a.rotDegPerMin == 0 && b.rotDegPerMin == 4)
        #expect(abs(b.headingDeg - 4.0 / 60 * 40) < 1e-9)       // 60 s 起转，到 100 s 转了 40 s
        #expect(b.lon > a.lon && b.lat > a.lat)
    }

    @Test func gnssSentencesAreParseableAndValid() throws {
        let lines = ScenarioSentences.gnss(Scenario.berthing.truth(at: 5), utcSecondOfDay: 8 * 3600)
        var got = 0
        for l in lines {
            let s = try NMEA.parse(l).get()
            if case .rmc(let r)? = NMEAStandardDecoder.decode(s) { #expect(r.valid && abs(r.latitude! - 31.2) < 1e-3); got += 1 }
            if case .gga(let g)? = NMEAStandardDecoder.decode(s) { #expect(g.valid); got += 1 }
            if case .vtg(let v)? = NMEAStandardDecoder.decode(s) { #expect(v.valid); got += 1 }
        }
        #expect(got == 3)
    }
}

@Suite(.serialized) struct TransportTests {
    @Test func tcpEndToEndLoopbackIntoFusion() async throws {
        let server = try EmitterServer(scenario: .berthing, timeScale: 50)
        try await server.start()
        defer { server.stop() }

        var cfg = TCPSourceConfig(host: "127.0.0.1", port: server.port)
        cfg.silenceTimeout = 3
        var framer = LineFramer(), asm = AISAssembler(), fusion = OwnShipFusion()
        let t0 = ContinuousClock.now
        var connected = false, nmea = 0, vdo = 0
        let deadline = t0 + .seconds(15)

        loop: for await ev in TCPSource.events(cfg) {
            let now = t0.duration(to: .now).inSeconds
            switch ev {
            case .connected: connected = true
            case .data(let bytes):
                for line in framer.feed(bytes) {
                    guard case .success(let s) = NMEA.parse(line) else { continue }
                    if let d = NMEAStandardDecoder.decode(s) { fusion.ingest(d, source: "plug", at: now); nmea += 1 }
                    else if let pkt = asm.accept(s), pkt.isOwnShip,
                            let bits = AISBits(payload: pkt.payload, fillBits: pkt.fillBits),
                            case .position(let p)? = AISDecoder.decode(bits) { fusion.ingest(ownAIS: p, source: "vdo", at: now); vdo += 1 }
                }
                if vdo >= 12 && nmea >= 100 { break loop }
            default: break
            }
            if ContinuousClock.now > deadline { break loop }
        }
        #expect(connected)
        #expect(vdo >= 12 && nmea >= 100, "vdo=\(vdo) nmea=\(nmea)")
        let snap = fusion.snapshot(at: t0.duration(to: .now).inSeconds)
        #expect(snap.position?.origin == .gnss && snap.position?.fresh == true)
        #expect(snap.heading?.origin == .ownAIS)
        #expect(abs((snap.position?.value.latitude ?? 0) - 31.2) < 0.01)
        #expect(framer.droppedOverlong == 0 && asm.discarded == 0)
    }

    @Test func tcpRefusedReportsDisconnectAndRetries() async throws {
        var cfg = TCPSourceConfig(host: "127.0.0.1", port: 1)    // 无人监听
        cfg.backoffInitial = 0.1; cfg.connectTimeout = 2
        var disconnects = 0, connecting = 0
        for await ev in TCPSource.events(cfg) {
            if case .disconnected = ev { disconnects += 1 }
            if case .connecting = ev { connecting += 1 }
            if disconnects >= 2 { break }
        }
        #expect(disconnects >= 2 && connecting >= 2)
    }

    @Test func tcpSilenceWatchdogFires() async throws {
        // 起一个只接受连接、不发数据的服务端
        let server = try EmitterServer(scenario: .steady, timeScale: 0.001)   // 约 1000 s 才发一次
        try await server.start()
        defer { server.stop() }
        var cfg = TCPSourceConfig(host: "127.0.0.1", port: server.port)
        cfg.silenceTimeout = 1
        var sawSilent = false
        let start = ContinuousClock.now
        for await ev in TCPSource.events(cfg) {
            if case .silent = ev { sawSilent = true; break }
            if start.duration(to: .now) > .seconds(6) { break }
        }
        #expect(sawSilent)
    }

    @Test func udpReceivesUnicastDatagram() async throws {
        let port: UInt16 = 38_511
        var got: [UInt8] = []
        let sender = Task {
            try? await Task.sleep(for: .milliseconds(400))
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET)
            a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
            let msg = Array("$GPHDT,1.0,T*00\r\n".utf8)
            _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, msg, msg.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            close(fd)
        }
        let start = ContinuousClock.now
        for await ev in UDPSource.events(.init(port: port)) {
            if case .data(let d) = ev { got = d; break }
            if start.duration(to: .now) > .seconds(5) { break }
        }
        sender.cancel()
        #expect(String(decoding: got, as: UTF8.self).hasPrefix("$GPHDT"))
    }
}
