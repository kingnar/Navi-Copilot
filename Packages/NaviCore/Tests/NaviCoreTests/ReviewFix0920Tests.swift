import Testing
import Foundation
@testable import NaviCore

/// 0.9.20 Claude Code 复审回归测试（C-01 / C-02 / C-03 / C-11 纯逻辑部分）。
@Suite struct ReviewFix0920Tests {
    // MARK: C-01 管线模式闸门

    @Test func onlyLiveModeAllowsSideEffects() {
        #expect(PipelineMode.live.allowsLiveSideEffects)
        #expect(!PipelineMode.demo.allowsLiveSideEffects)
        #expect(!PipelineMode.replay.allowsLiveSideEffects)
    }

    // MARK: C-02 沿用上次船舶的时间窗

    @Test func fallbackWindowBoundaries() {
        let now = 1_800_000_000.0
        let w = OwnShipFallback.defaultWindowSeconds
        #expect(OwnShipFallback.allowed(lastSeenUnix: now - 60, nowUnix: now))
        #expect(OwnShipFallback.allowed(lastSeenUnix: now - w, nowUnix: now))          // 边界含
        #expect(!OwnShipFallback.allowed(lastSeenUnix: now - w - 1, nowUnix: now))     // 超窗视为已换船
        #expect(!OwnShipFallback.allowed(lastSeenUnix: now + 5, nowUnix: now))         // 档案时间在未来：不可信
        #expect(!OwnShipFallback.allowed(lastSeenUnix: .nan, nowUnix: now))
        #expect(!OwnShipFallback.allowed(lastSeenUnix: now, nowUnix: now, window: 0))
    }

    private func cachedRecord() -> VesselRecord {
        let st = OwnStatic(mmsi: 412000001, name: "OLD", callsign: nil, imo: nil, shipType: 70,
                           dims: ShipDimensions(toBow: 150, toStern: 40, toPort: 15, toStarboard: 15),
                           draughtMetres: 9.5, destination: nil, updatedAt: 0)
        return VesselRecord(aisStatic: st, lastSeenUnix: 1_800_000_000)
    }

    private func resolve(record: VesselRecord?, live: OwnStatic? = nil, confirmed: Bool) -> OwnShipProfile.Resolved {
        OwnShipProfile.resolve(
            dimsMode: .auto, draughtMode: .auto, antennaMode: .followPositionSource,
            positionOrigin: .gnss, live: live, record: record,
            manualDims: ShipDimensions(toBow: 120, toStern: 70, toPort: 16, toStarboard: 16), manualDraught: 10,
            manualDimsSet: false, manualDraughtSet: false, manualPPUOffset: nil,
            allowDemoDefault: false, recordConfirmed: confirmed)
    }

    @Test func unconfirmedRecordIsFlaggedAndExplained() {
        let r = resolve(record: cachedRecord(), confirmed: false)
        #expect(r.dimsSource == .cached)
        #expect(r.effectiveDims?.length == 190)
        #expect(r.recordUnconfirmed)
        #expect(r.issues.contains { $0.contains("未收到本船 AIS 确认") })
    }

    @Test func confirmedRecordOrLiveStaticIsNotFlagged() {
        let confirmed = resolve(record: cachedRecord(), confirmed: true)
        #expect(!confirmed.recordUnconfirmed)
        #expect(!confirmed.issues.contains { $0.contains("未收到本船 AIS 确认") })
        // 本次已有 VDO 静态（尺寸与吃水都来自 live）：即便调用方标了未确认，也没有用到旧档案，不得误报
        let rec = cachedRecord()
        let live = OwnStatic(mmsi: 412000002, name: "NEW", callsign: nil, imo: nil, shipType: 70,
                             dims: ShipDimensions(toBow: 100, toStern: 20, toPort: 10, toStarboard: 10),
                             draughtMetres: 7.0, destination: nil, updatedAt: 1)
        let l = resolve(record: rec, live: live, confirmed: false)
        #expect(l.dimsSource == .ais && l.draughtSource == .ais)
        #expect(!l.recordUnconfirmed)
    }

    @Test func noRecordMeansNoEffectiveDims() {
        // 超出时间窗后调用方不再传 record：实船模式必须是「未知」而不是旧船尺寸
        let r = resolve(record: nil, confirmed: true)
        #expect(r.effectiveDims == nil)
    }

    // MARK: C-03 锚更位置失效监视

    @Test func anchorLossRespectsGraceThenAlertsAndAcknowledges() {
        var m = AnchorLossMonitor(graceSeconds: 10)
        m.update(positionValid: true, at: 0)
        m.update(positionValid: false, at: 1)
        m.update(positionValid: false, at: 10.9)
        #expect(!m.lost && !m.shouldAlert)               // 宽限期内不报
        m.acknowledge()                                  // 宽限期内的确认必须被忽略，不能提前吞掉随后的告警
        m.update(positionValid: false, at: 11)
        #expect(m.lost && m.shouldAlert)
        m.acknowledge()
        #expect(m.acknowledged && !m.shouldAlert)
        m.update(positionValid: false, at: 60)
        #expect(m.lost && !m.shouldAlert)                // 确认后持续失效不再重响
    }

    @Test func anchorLossResetsOnRecoveryAndRealertsOnNextLoss() {
        var m = AnchorLossMonitor(graceSeconds: 5)
        m.update(positionValid: false, at: 0)
        m.update(positionValid: false, at: 6)
        m.acknowledge()
        m.update(positionValid: true, at: 7)             // 位置恢复：全部复位
        #expect(!m.lost && !m.acknowledged)
        m.update(positionValid: false, at: 8)
        m.update(positionValid: false, at: 12)
        #expect(!m.lost)                                  // 新一轮失效重新计宽限
        m.update(positionValid: false, at: 13)
        #expect(m.shouldAlert)
    }

    // MARK: C-13 DPT / HDM 校验

    @Test func dptRejectsNegativeAndNonFiniteDepth() throws {
        func decode(_ body: String) throws -> NMEAData? {
            NMEAStandardDecoder.decode(try NMEA.parse(NMEA.sentence(body: body)).get())
        }
        if case .dpt(let d)? = try decode("SDDPT,12.3,0.5") { #expect(d.depthMeters == 12.3 && d.offsetMeters == 0.5) }
        else { Issue.record("合法 DPT 应解码") }
        // 换能器偏移可为负（至龙骨），但水深本身不得为负 / NaN
        if case .dpt(let d)? = try decode("SDDPT,8.0,-3.0") { #expect(d.offsetMeters == -3.0) }
        else { Issue.record("负偏移的 DPT 应解码") }
        #expect(try decode("SDDPT,-5.0,0.0") == nil)
        #expect(try decode("SDDPT,nan,0.0") == nil)
    }

    @Test func hdmRejectsOutOfRangeAndNonFinite() throws {
        func hdm(_ body: String) throws -> Double?? {
            if case .hdm(let h)? = NMEAStandardDecoder.decode(try NMEA.parse(NMEA.sentence(body: body)).get()) { return .some(h.magneticHeading) }
            return nil
        }
        #expect(try hdm("HEHDM,123.4,M") == .some(123.4))
        #expect(try hdm("HEHDM,360.0,M") == .some(0))
        #expect(try hdm("HEHDM,999.0,M") == .some(nil))
        #expect(try hdm("HEHDM,nan,M") == .some(nil))
    }
}
