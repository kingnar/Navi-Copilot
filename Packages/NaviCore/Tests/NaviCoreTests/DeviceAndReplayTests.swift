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

// MARK: - 日志多格式 / 摘要 / 回放游标

@Suite struct RecordingFormatTests {
    private let gga = "$GPGGA,000000,3100.0000,N,12100.0000,E,1,08,0.9,1.0,M,0.0,M,,*57"
    private let rmc = "$GPRMC,000001,A,3100.0000,N,12100.0000,E,5.0,90.0,061226,,,A*74"

    @Test func detectsNaviLog() {
        let text = RecordLine(monotonic: 1, utc: "2026-12-06T08:00:00.000Z", source: "plug", raw: gga).encoded() + "\n"
            + RecordLine(monotonic: 2, utc: "2026-12-06T08:00:01.000Z", source: "plug", raw: rmc).encoded()
        let p = Recording.parseAny(text)
        #expect(p.format == .naviLog && p.lines.count == 2 && p.skipped == 0)
        #expect(p.startUTC != nil)
    }

    @Test func detectsEpochMillisLogAndRebasesMonotonic() {
        let text = "1765000000000\tTCP\t\(gga)\n1765000001500\tTCP\t\(rmc)\n"
        let p = Recording.parseAny(text)
        #expect(p.format == .epochMillisLog && p.lines.count == 2)
        #expect(p.lines[0].monotonic == 0 && p.lines[1].monotonic == 1.5)
        #expect(p.lines[1].source == "TCP" && p.lines[1].raw == rmc)
        #expect(abs(p.duration - 1.5) < 1e-9)
    }

    @Test func plainNMEAGetsOneSecondPerPositionFix() {
        let text = [gga, "$GPHDT,10.0,T*00", rmc, "!AIVDM,1,1,,A,15M67FC000G?ufbE`FepT@3n00Sa,0*5C", gga].joined(separator: "\n")
        let p = Recording.parseAny(text)
        #expect(p.format == .plainNMEA && p.lines.count == 5)
        #expect(p.lines.map(\.monotonic) == [0, 1, 1, 2, 2])      // GGA 之后 +1 s；HDT 与 RMC 同属第二个节拍
        #expect(p.lines.allSatisfy { $0.source == "file" })
    }

    @Test func garbageIsSkippedAndEmptyIsUnknown() {
        #expect(Recording.parseAny("hello\nworld\n").format == .unknown)
        #expect(Recording.parseAny("").lines.isEmpty)
        let p = Recording.parseAny("\(gga)\nnot nmea\n\(rmc)\n")
        #expect(p.lines.count == 2 && p.skipped == 1)
    }
}

@Suite struct RecordingSummaryTests {
    @Test func naviLogDurationFromHeadAndTail() {
        let all = (0..<100).map { RecordLine(monotonic: Double($0) * 2, utc: "2026-12-06T08:\(String(format: "%02d", $0 / 30)):\(String(format: "%02d", ($0 * 2) % 60)).000Z", source: "p", raw: "$GPHDT,1.0,T*00").encoded() }
        let text = all.joined(separator: "\n") + "\n"
        let headText = String(text.prefix(300))
        let tailText = String(text.suffix(300))
        let s = RecordingSummary.summarize(head: headText, tail: tailText, byteCount: text.utf8.count)
        #expect(s.format == .naviLog)
        #expect(s.durationSeconds == 198)
        #expect(s.firstUTC != nil)
    }

    @Test func smallFileUsesHeadOnly() {
        let text = RecordLine(monotonic: 0, utc: "2026-12-06T08:00:00.000Z", source: "p", raw: "$GPHDT,1.0,T*00").encoded() + "\n"
            + RecordLine(monotonic: 5, utc: "2026-12-06T08:00:05.000Z", source: "p", raw: "$GPHDT,2.0,T*00").encoded() + "\n"
        let s = RecordingSummary.summarize(head: text, tail: text, byteCount: text.utf8.count)
        #expect(s.durationSeconds == 5)
    }
}

@Suite struct ReplayCursorTests {
    @Test func sleepIsDtOverSpeedCappedAtTwoSeconds() {
        var c = ReplayCursor(times: [0, 1, 1.5, 100], speed: 2)
        #expect(c.next()! == (0, 0))
        #expect(c.next()! == (1, 0.5))
        #expect(c.next()! == (2, 0.25))
        #expect(c.next()! == (3, 2.0))               // 98.5 s 断流被截到 2 s
        #expect(c.next() == nil && c.isFinished)
    }

    @Test func speedIsClamped() {
        #expect(ReplayCursor(times: [0], speed: 0.01).speed == 0.1)
        #expect(ReplayCursor(times: [0], speed: 99).speed == 10)
        #expect(ReplayCursor(times: [0], speed: .nan).speed == 1)
    }

    @Test func seekByTimeWithPreRoll() {
        let times = (0...600).map(Double.init)       // 600 s，每秒一行
        var c = ReplayCursor(times: times)
        let r = c.seek(fraction: 0.5)                // 300 s
        #expect(r.target == 300)
        #expect(r.preRollStart == 240)               // 提前 60 s 预滚
        #expect(c.index == 240)
        let head = c.seek(fraction: 0.05)            // 30 s → 预滚起点夹到 0
        #expect(head.preRollStart == 0 && head.target == 30)
        let tail = c.seek(fraction: 2)               // 越界夹到 1
        #expect(tail.target == 600)
    }

    @Test func progressAndElapsed() {
        var c = ReplayCursor(times: [10, 20, 30, 40])
        _ = c.next(); _ = c.next()
        #expect(c.elapsedSeconds == 20 && c.totalSeconds == 30)
        #expect(abs(c.progress - 2.0 / 3.0) < 1e-9)
    }
}

@Suite struct ReplayCursorPeekTests {
    @Test func peekDoesNotAdvanceAndAdvanceMovesOnce() {
        var c = ReplayCursor(times: [0, 1, 3], speed: 1)
        #expect(c.peek()! == (0, 0)); #expect(c.peek()! == (0, 0)); #expect(c.index == 0)
        c.advance()
        #expect(c.peek()! == (1, 1)); #expect(c.index == 1)
        c.advance(); c.advance(); c.advance()
        #expect(c.index == 3 && c.peek() == nil && c.isFinished)       // 越界 advance 不越过末尾
    }
}
