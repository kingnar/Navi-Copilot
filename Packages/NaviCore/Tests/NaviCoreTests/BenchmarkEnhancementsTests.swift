import Foundation
import Testing
@testable import NaviCore

@Suite("F-01 / F-03 磁航向隔离、时钟偏差与跨源刚体折算")
struct OwnShipFusionSafetyTests {
    @Test("HDM 绝不进入真艏向融合，仅记录磁航向参考")
    func hdmNeverEntersFusion() {
        var f = OwnShipFusion()
        if case .success(let rmc) = NMEA.parse("$GPRMC,120000,A,3100.0,N,12100.0,E,5.0,090.0,081226,005.0,W*49") {
            if let d = NMEAStandardDecoder.decode(rmc) { f.ingest(d, source: "gnss", at: 10) }
        }
        // 直接构造 HDM 数据送入融合
        f.ingest(.hdm(.init(magneticHeading: 123.4)), source: "compass", at: 10.5)
        let s = f.snapshot(at: 11)
        #expect(s.heading == nil)
        #expect(s.latestMagneticHeading == 123.4)
    }

    @Test("HDG 缺本句磁差时不复用旧 RMC 磁差")
    func hdgDoesNotReuseStaleVariation() {
        var f = OwnShipFusion()
        f.ingest(.rmc(.init(utc: "120000", date: "081226", statusA: true, latitude: 31, longitude: 121, sogKnots: 5, cogTrue: 90, magneticVariation: -5, mode: "A")), source: "gnss", at: 10)
        // 无 variation 的 HDG 必须被拒
        f.ingest(.hdg(.init(magneticHeading: 100, deviation: 0, variation: nil)), source: "compass", at: 11)
        #expect(f.snapshot(at: 12).heading == nil)
        // 带本句 variation 的 HDG 正常换算
        f.ingest(.hdg(.init(magneticHeading: 100, deviation: 1, variation: -5)), source: "compass", at: 12)
        let h = f.snapshot(at: 12.1).heading?.value ?? 0
        #expect(abs(h - 96.0) < 0.2)
    }

    @Test("ZDA 与本机时钟偏差 >10s 时触发告警并停用 VDO 秒戳扣减")
    func zdaClockSkewGuard() {
        var f = OwnShipFusion()
        let zda = NMEAData.ZDA(utc: "120000", day: 8, month: 12, year: 2026, unixSeconds: 1_796_731_200)
        // 假设本机 UTC 偏差 30 秒
        f.ingest(.zda(zda), source: "gnss", at: 10, utcNow: 1_796_731_230)
        let s1 = f.snapshot(at: 10.5)
        #expect(s1.clockSkewWarning == true)
        let pos = AISPosition(type: 1, repeatIndicator: 0, mmsi: 412345678, navStatus: 0, rotRaw: 0,
                              sogRaw: 50, accuracy: true, lonRaw: 72_600_000, latRaw: 18_600_000,
                              cogRaw: 900, headingRaw: 90, second: 10)
        f.ingest(ownAIS: pos, source: "VDO", at: 11, utcNow: 1_796_731_230)
        // 停用秒戳扣减后，ageSeconds 应仅等于 12 - 11 = 1 s，不会被扣成 20 s
        let age = f.snapshot(at: 12).position?.ageSeconds ?? 99
        #expect(abs(age - 1.0) < 0.1)
    }

    @Test("跨源位置与速度天线刚体运动学折算误差 < 0.5 cm/s")
    func crossAntennaVelocityTranslation() {
        // 船长 200 m，AIS 天线在船尾前 50 m (toStern=50)，GNSS 翼桥在船首处 (toStern=190)，Δx = 140 m
        let velDims = ShipDimensions(toBow: 150, toStern: 50, toPort: 16, toStarboard: 16)
        let posDims = ShipDimensions(toBow: 10, toStern: 190, toPort: 16, toStarboard: 16)
        // 船以 15°/min 右转，AIS 主桅处仅有纵向 2 kn，翼桥应有额外向右横移速度 r*140 ≈ 0.6109 m/s ≈ 1.187 kn
        let res = ShipKinematics.translateVelocity(sogKnots: 2.0, cogDeg: 0, headingDeg: 0, rotDegPerMin: 15.0,
                                                   fromVelDims: velDims, toPosDims: posDims)
        #expect(res.translated == true)
        let rRad = 15.0 * .pi / 10800.0
        let expectedLat = rRad * 140.0
        let actualLat = (res.sogKnots * Units.mpsPerKnot) * sin(res.cogDeg * .pi / 180)
        #expect(abs(actualLat - expectedLat) < 0.005)
    }
}

@Suite("AIS 扩展报文（Type 4/9/14/21）与目标库")
struct AISExtendedGoldenTests {
    @Test("解码 Type 21 虚拟航标与 Type 14 安全广播")
    func decodeAtonAndSafety() throws {
        // 构造 Type 21 至少 272 bit
        var w = BitWriter()
        w.put(21, 6); w.put(0, 2); w.put(994121001, 30)
        w.put(5, 5) // aidType
        w.putText("TEST VIRT ATON", chars: 20)
        w.put(1, 1) // accuracy
        w.putSigned(Int(121.5 * 600_000), 28)
        w.putSigned(Int(31.2 * 600_000), 27)
        w.put(5, 9); w.put(5, 9); w.put(5, 6); w.put(5, 6)
        w.put(0, 4) // epfd
        w.put(10, 6) // sec
        w.put(1, 1) // offPosition
        w.put(0, 8) // regional
        w.put(1, 1) // raim
        w.put(1, 1) // virtualAton
        w.put(0, 1) // assigned
        w.put(0, 1) // spare -> total 272 bits
        let (payload, fill) = w.armoredPayload()
        let bits = try #require(AISBits(payload: payload, fillBits: fill))
        let msg = AISDecoder.decode(bits)
        guard case .aton(let a) = msg else { Issue.record("期望 Type 21"); return }
        #expect(a.virtualAton == true)
        #expect(a.offPosition == true)
        #expect(a.name.contains("TEST VIRT ATON"))

        var store = AISTargetStore()
        store.ingest(msg!, at: 100)
        #expect(store.targets[994121001]?.category == .aton)
        #expect(store.targets[994121001]?.virtualAton == true)

        // Type 14 安全广播
        var w14 = BitWriter()
        w14.put(14, 6); w14.put(0, 2); w14.put(412000999, 30); w14.put(0, 2)
        w14.putText("PAN PAN TEST", chars: 12)
        let (p14, f14) = w14.armoredPayload()
        let b14 = try #require(AISBits(payload: p14, fillBits: f14))
        guard case .safetyBroadcast(let sb) = AISDecoder.decode(b14) else { Issue.record("期望 Type 14"); return }
        #expect(sb.text.contains("PAN PAN"))
        store.ingest(.safetyBroadcast(sb), at: 101)
        #expect(store.safetyMessages.count == 1)

        // Type 9 SAR 航空器（整节速度，总长 168 bits：38 + 23 + 55 + 18 + 34）
        var w9 = BitWriter()
        w9.put(9, 6); w9.put(0, 2); w9.put(111412001, 30)
        w9.put(120, 12); w9.put(95, 10); w9.put(1, 1)
        w9.putSigned(Int(121.5 * 600_000), 28); w9.putSigned(Int(31.2 * 600_000), 27)
        w9.put(1800, 12); w9.put(15, 6); w9.put(0, 34)
        let (p9, f9) = w9.armoredPayload()
        let b9 = try #require(AISBits(payload: p9, fillBits: f9))
        guard case .sarAircraft(let sar) = AISDecoder.decode(b9) else { Issue.record("期望 Type 9"); return }
        #expect(sar.altitudeMeters == 120)
        #expect(sar.sogKnots == 95)

        // Type 4 基站报告（总长 168 bits）
        var w4 = BitWriter()
        w4.put(4, 6); w4.put(0, 2); w4.put(4120001, 30)
        w4.put(2026, 14); w4.put(12, 4); w4.put(8, 5); w4.put(12, 5); w4.put(30, 6); w4.put(45, 6)
        w4.put(1, 1)
        w4.putSigned(Int(121.5 * 600_000), 28); w4.putSigned(Int(31.2 * 600_000), 27)
        w4.put(0, 34)
        let (p4, f4) = w4.armoredPayload()
        let b4 = try #require(AISBits(payload: p4, fillBits: f4))
        guard case .baseStation(let bs) = AISDecoder.decode(b4) else { Issue.record("期望 Type 4"); return }
        #expect(bs.year == 2026 && bs.month == 12 && bs.day == 8)
    }
}

@Suite("操纵辅助（扫海宽度 / Trial ROT / 停船估算 / WOL / 锚泊 / STS / GPX）")
struct ManoeuvringAndBerthingEnhancementTests {
    @Test("扫海有效占道宽度 W_eff = L|sinβ| + B|cosβ| 与 Trial ROT 半径")
    func sweptPathAndTrialROT() {
        let dims = ShipDimensions(toBow: 150, toStern: 50, toPort: 15, toStarboard: 15) // 200 x 30
        let sp = ManoeuvringAids.sweptPath(sogKnots: 6, cogDeg: 10, headingDeg: 0, rotDegPerMin: 0, dims: dims)
        #expect(sp != nil)
        let expectedW = 200.0 * sin(10.0 * Double.pi / 180.0) + 30.0 * cos(10.0 * Double.pi / 180.0)
        #expect(abs((sp?.effectiveWidthMeters ?? 0) - expectedW) < 0.05)

        let tr = ManoeuvringAids.trialROT(sogKnots: 10, cogDeg: 0, headingDeg: 0, trialRotDegPerMin: 15, dims: dims)
        let expectedR = (10 * Units.mpsPerKnot) / (15 * .pi / 10800)
        #expect(abs((tr?.turningRadiusMeters ?? 0) - expectedR) < 0.5)
    }

    @Test("停船估算器：-1.0 kn/min 减速下 TTS/DTS 解析正确")
    func stoppingEstimator() {
        var est = StoppingEstimator(windowSeconds: 60)
        var last: StoppingEstimate?
        for i in 0...30 {
            let t = Double(i) * 2.0
            let sog = 10.0 - (t / 60.0) * 1.0 // -1.0 kn/min
            last = est.update(sogKnots: sog, at: t)
        }
        #expect(last != nil)
        #expect(abs((last?.accelKnotsPerMin ?? 0) + 1.0) < 0.05)
        #expect((last?.timeToStopSeconds ?? 0) > 400)
        #expect((last?.distanceToStopMeters ?? 0) > 1000)
    }

    @Test("WOL 转向线、锚泊走锚与 STS 并靠生成")
    func wolAnchorAndSTS() {
        let r = Route(name: "Test", points: [
            Waypoint(lat: 31.0, lon: 121.0),
            Waypoint(lat: 31.03, lon: 121.0),
            Waypoint(lat: 31.03, lon: 121.03, turnRadiusNm: 0.3)
        ])
        let wols = RouteNav.wheelOverLines(r, shipLengthMeters: 150)
        #expect(wols.count == 1)
        #expect(wols[0].distanceBeforeWaypointMeters >= 150)

        let dp = AnchorWatch.dropPoint(lat: 31.0, lon: 121.0, headingDeg: 0, toBow: 100, forwardOffsetMeters: 20)
        let cfg = AnchorWatchConfig(active: true, anchorLat: dp.lat, anchorLon: dp.lon, scopeMeters: 80, alarmRadiusMeters: 150)
        let ok = AnchorWatch.evaluate(config: cfg, lat: 31.0, lon: 121.0)
        #expect(ok?.dragging == false)
        let drag = AnchorWatch.evaluate(config: cfg, lat: 31.005, lon: 121.0)
        #expect(drag?.dragging == true)

        var tg = AISTarget(mmsi: 412000111, lastSeen: 10)
        tg.lat = 31.0; tg.lon = 121.0; tg.headingDeg = 0; tg.lastPositionAt = 10
        tg.dims = ShipDimensions(toBow: 100, toStern: 50, toPort: 15, toStarboard: 15)
        let sts = BerthLine.fromSTS(target: tg, ownLat: 31.0, ownLon: 121.001, now: 12)
        #expect(sts != nil)
        #expect(sts?.kind == .side)
    }
}

/// 审核 S1-4：STS 目标位置过期 / 无可靠艏向时必须明确拒绝，而不是沿用旧位置或噪声 COG。
@Suite struct STSLineGateTests {
    private func target(heading: Double? = 0, cog: Double? = nil, sog: Double? = nil, positionAt: Double? = 100) -> AISTarget {
        var tg = AISTarget(mmsi: 412000111, lastSeen: 100)
        tg.lat = 31.0; tg.lon = 121.0
        tg.headingDeg = heading; tg.cogDeg = cog; tg.sogKnots = sog; tg.lastPositionAt = positionAt
        tg.dims = ShipDimensions(toBow: 100, toStern: 50, toPort: 15, toStarboard: 15)
        return tg
    }
    private func result(_ tg: AISTarget, now: Double = 105) -> BerthLine.STSResult {
        BerthLine.sts(target: tg, ownLat: 31.0, ownLon: 121.001, now: now)
    }

    @Test func freshTargetWithTrueHeadingGivesLine() {
        guard case .line(let l) = result(target()) else { Issue.record("应生成 STS 线"); return }
        #expect(l.kind == .side)
    }

    @Test func stalePositionIsRejected() {
        #expect(result(target(positionAt: 100), now: 100 + 31) == .issue(.positionStale(ageSeconds: 31)))
        #expect(result(target(positionAt: nil)) == .issue(.noPosition))
        if case .issue(.positionStale) = result(target(positionAt: 500), now: 100) {} else { Issue.record("未来时间戳应拒绝") }
    }

    @Test func cogOnlyAcceptedAboveMinimumSpeed() {
        #expect(result(target(heading: nil, cog: 90, sog: 0.5)) == .issue(.noHeading))     // 低速 COG 是噪声
        #expect(result(target(heading: nil, cog: nil, sog: 5)) == .issue(.noHeading))
        if case .line = result(target(heading: nil, cog: 90, sog: 3)) {} else { Issue.record("SOG ≥ 2 kn 的 COG 应可代用") }
    }

    @Test func missingDimensionsIsRejected() {
        var tg = target(); tg.dims = nil
        #expect(result(tg) == .issue(.noDimensions))
    }
}

private struct BitWriter {
    var bits: [UInt8] = []
    mutating func put(_ val: Int, _ count: Int) {
        for i in stride(from: count - 1, through: 0, by: -1) {
            bits.append(UInt8((val >> i) & 1))
        }
    }
    mutating func putSigned(_ val: Int, _ count: Int) {
        put(val, count)
    }
    mutating func putText(_ s: String, chars: Int) {
        let padded = s.padding(toLength: chars, withPad: "@", startingAt: 0)
        for ch in padded.utf8.prefix(chars) {
            let v: Int
            if ch >= 64 && ch <= 95 { v = Int(ch - 64) }
            else if ch >= 32 && ch <= 63 { v = Int(ch) }
            else { v = 32 }
            put(v, 6)
        }
    }
    func armoredPayload() -> (payload: String, fillBits: Int) {
        let rem = bits.count % 6
        let fill = rem == 0 ? 0 : (6 - rem)
        var padded = bits
        for _ in 0..<fill { padded.append(0) }
        var out = ""
        for i in stride(from: 0, to: padded.count, by: 6) {
            var v = 0
            for j in 0..<6 { v = (v << 1) | Int(padded[i + j]) }
            let ch = v < 40 ? v + 48 : v + 56
            out.append(Character(UnicodeScalar(ch)!))
        }
        return (out, fill)
    }
}

@Suite struct StoppingEstimatorGuardTests {
    @Test func sogGlitchDoesNotProduceStopDistance() {
        var e = StoppingEstimator(windowSeconds: 60)
        var last: StoppingEstimate?
        // 10 kn → 0.5 kn 在 20 s 内（≈ −28 kn/min）：不可信
        for (i, v) in [10.0, 8.0, 5.0, 2.0, 0.5, 0.5].enumerated() { last = e.update(sogKnots: v, at: Double(i) * 4) ?? last }
        #expect(last != nil && last?.timeToStopSeconds == nil && last?.distanceToStopMeters == nil)
    }

    @Test func realisticDecelerationStillEstimated() {
        var e = StoppingEstimator(windowSeconds: 60)
        var last: StoppingEstimate?
        for i in 0..<20 { last = e.update(sogKnots: 8.0 - 0.1 * Double(i), at: Double(i) * 3) ?? last }   // ≈ −2 kn/min
        #expect(last?.timeToStopSeconds != nil && last!.distanceToStopMeters! > 0)
    }
}
