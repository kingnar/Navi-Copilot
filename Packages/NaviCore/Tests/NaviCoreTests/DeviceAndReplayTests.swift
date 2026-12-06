import Testing
@testable import NaviCore

@Suite struct DevicePresetTests {
    @Test func recommendsSameSubnetFirst() {
        let r = DevicePresets.recommended(forLocalIPv4: "10.10.100.7")
        #expect(r.first?.host == "10.10.100.254")
        #expect(r.count == DevicePresets.all.count)
        #expect(DevicePresets.recommended(forLocalIPv4: nil).count == DevicePresets.all.count)
    }

    @Test func privateAndLoopbackClassification() {
        for ip in ["10.0.0.1", "172.16.0.1", "172.31.255.1", "192.168.1.1"] { #expect(DevicePresets.isPrivateIPv4(ip), "\(ip)") }
        for ip in ["172.32.0.1", "8.8.8.8", "192.169.0.1", "300.1.1.1", "abc"] { #expect(!DevicePresets.isPrivateIPv4(ip), "\(ip)") }
        #expect(DevicePresets.isLoopback("127.0.0.1") && !DevicePresets.isLoopback("192.168.1.1"))
    }
}

@Suite struct RecordingTests {
    @Test func roundTripPreservesRawLinesIncludingBadChecksum() {
        let lines = [
            RecordLine(monotonic: 1.0, utc: "2026-12-06T08:00:00Z", source: "plug", raw: NMEA.sentence(body: "GPHDT,10.0,T")),
            RecordLine(monotonic: 1.5, utc: "2026-12-06T08:00:00.5Z", source: "plug", raw: "$GPHDT,11.0,T*00"),   // 故意错校验和
            RecordLine(monotonic: 11.5, utc: "2026-12-06T08:00:10.5Z", source: "vdo", raw: "!AIVDO,1,1,,A,15M67FC000G?ufbE`FepT@3n00Sa,0*5C"),
        ]
        let text = lines.map { $0.encoded() }.joined(separator: "\n") + "\n"
        let parsed = Recording.parse(text)
        #expect(parsed.skipped == 0)
        #expect(parsed.lines.map(\.raw) == lines.map(\.raw))
        #expect(parsed.lines.map(\.source) == lines.map(\.source))
        #expect(parsed.lines.map { $0.monotonic } == lines.map { $0.monotonic })
    }

    @Test func tabsAndNewlinesAreSanitizedAndGarbageSkipped() {
        let l = RecordLine(monotonic: 0, utc: "u", source: "a\tb", raw: "x\ny")
        #expect(RecordLine.decode(l.encoded())?.raw == "x y")
        let r = Recording.parse("# 注释\nnot a record\n\(l.encoded())\n")
        #expect(r.lines.count == 1 && r.skipped == 1)
    }

    @Test func replayScheduleSpeedAndGapCompression() {
        let ls = [0.0, 1.0, 3.0, 100.0].map { RecordLine(monotonic: $0, utc: "", source: "s", raw: "r") }
        let normal = ReplaySchedule(lines: ls, speed: 1, maxGap: 5)
        #expect(normal.items.map(\.at) == [0, 1, 3, 8])        // 97 s 的停顿压成 5 s
        let fast = ReplaySchedule(lines: ls, speed: 2, maxGap: 5)
        #expect(fast.items.map(\.at) == [0, 0.5, 1.5, 6.5])
    }
}

@Suite struct RecordReplayConsistencyTests {
    private func pipeline(_ rawLines: [(Double, String)]) -> OwnShipSnapshot {
        var asm = AISAssembler(), fusion = OwnShipFusion()
        var last = 0.0
        for (t, line) in rawLines {
            last = t
            guard case .success(let s) = NMEA.parse(line) else { continue }
            if let d = NMEAStandardDecoder.decode(s) { fusion.ingest(d, source: "plug", at: t) }
            else if let pkt = asm.accept(s), pkt.isOwnShip, let bits = AISBits(payload: pkt.payload, fillBits: pkt.fillBits),
                    case .position(let p)? = AISDecoder.decode(bits) { fusion.ingest(ownAIS: p, source: "vdo", at: t) }
        }
        return fusion.snapshot(at: last)
    }

    @Test func recordedThenReplayedGivesIdenticalLinesAndFusion() {
        var original: [(Double, String)] = []
        for tick in 0..<120 {
            let truth = Scenario.berthing.truth(at: Double(tick))
            var lines = ScenarioSentences.gnss(truth, utcSecondOfDay: 8 * 3600 + tick)
            if tick % 10 == 0 { lines.append(ScenarioSentences.vdo(truth, second: tick)) }
            lines.append("$GPGGA,garbage*00")     // 故意夹一条错误语句
            for l in lines { original.append((Double(tick), l)) }
        }
        let text = original.map { RecordLine(monotonic: $0.0, utc: "u", source: "plug", raw: $0.1).encoded() }.joined(separator: "\n")
        let parsed = Recording.parse(text)
        #expect(parsed.skipped == 0 && parsed.lines.count == original.count)
        #expect(parsed.lines.map(\.raw) == original.map(\.1))
        let replayed = ReplaySchedule(lines: parsed.lines, speed: 1).items.map { ($0.line.monotonic, $0.line.raw) }
        #expect(pipeline(replayed) == pipeline(original))
        #expect(pipeline(original).position?.fresh == true)
    }
}
