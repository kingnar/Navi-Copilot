import Foundation

/// 本船尺寸 / 吃水的整体取值模式（向后兼容旧接口）。
public enum ProfileMode: String, Sendable, CaseIterable { case auto, manual }

/// 分项自动 / 手填模式（支持船长×船宽、吃水各自独立切换）。
public enum FieldMode: String, Sendable, CaseIterable, Codable { case auto, manual }

/// 天线参考点偏移模式。
public enum AntennaMode: String, Sendable, CaseIterable, Codable {
    /// 跟随当前活跃位置源：VDO 位置用 AIS A/B/C/D；PPU GNSS 优先用该船标定过的 PPU 偏移，否则沿用 AIS。
    case followPositionSource
    /// 保持船长×船宽自动来自 AIS，仅手填 PPU 在船上的摆放位置（距船首、距左舷）。
    case manualPPUOffset
}

/// 取值来源，用于界面角标。
public enum ProfileSource: String, Sendable, Equatable {
    case ais       // 本次连接收到的本船类型 5 / 19 / 24 或 $--SSD / $--VSD
    case cached    // 该 MMSI 历史档案库记录
    case manual    // 用户手填备选
    case `default` // 内置演示值（仅演示模式可用，实船不得当有效尺寸）
}

/// 本船尺寸、天线位置与吃水的有效值解析。手填底稿与自动值物理隔离，自动到达绝不覆盖手填底稿。
public enum OwnShipProfile {
    public struct Resolved: Sendable, Equatable {
        /// 用于界面展示的兜底尺寸；实船真比例船体与靠泊计算必须使用 `effectiveDims`。
        public var dims: ShipDimensions
        /// 实船有效尺寸：未收到 AIS/档案且未手填时在实船模式下为 `nil`（禁止拿 190m 演示值假算靠泊）。
        public var effectiveDims: ShipDimensions?
        public var dimsSource: ProfileSource
        public var antennaSource: ProfileSource
        public var draught: Double?
        public var draughtSource: ProfileSource
        /// 自动值未通过合理性检查时的说明（此时该值不被采用）。
        public var issues: [String]
        /// 尺寸 / 吃水 / 天线取自「沿用上次船舶」的档案，而本次尚未收到本船 AIS 确认（审核 C-02）。
        public var recordUnconfirmed: Bool = false
    }

    /// 合理性检查：长 5–500 m、宽 2–100 m、宽 ≤ 长；吃水 0.5–30 m。返回问题描述，空 = 通过。
    public static func sanity(dims: ShipDimensions?, draught: Double?) -> [String] {
        var out: [String] = []
        if let d = dims {
            if !(5...500).contains(d.length) { out.append(String(format: "船长 %.0f m 不在 5–500 m", d.length)) }
            if !(2...100).contains(d.beam) { out.append(String(format: "船宽 %.0f m 不在 2–100 m", d.beam)) }
            if d.beam > d.length { out.append("船宽大于船长") }
        }
        if let dr = draught, !(0.5...30).contains(dr) { out.append(String(format: "吃水 %.1f m 不在 0.5–30 m", dr)) }
        return out
    }

    /// 兼容旧版 6 参数调用（`allowDemoDefault = true` 以保持既有测试语义）。
    public static func resolve(mode: ProfileMode, live: OwnStatic?, cached: OwnStatic?,
                               manualDims: ShipDimensions, manualDraught: Double, manualSet: Bool) -> Resolved {
        let fm: FieldMode = (mode == .manual) ? .manual : .auto
        let rec = cached.map { VesselRecord(aisStatic: $0, lastSeenUnix: $0.updatedAt) }
        return resolve(dimsMode: fm, draughtMode: fm, antennaMode: .followPositionSource,
                       positionOrigin: nil, live: live, record: rec,
                       manualDims: manualDims, manualDraught: manualDraught,
                       manualDimsSet: manualSet, manualDraughtSet: manualSet,
                       manualPPUOffset: nil, allowDemoDefault: true)
    }

    /// 新版分项独立回退 + 双天线参考点解析。
    public static func resolve(
        dimsMode: FieldMode,
        draughtMode: FieldMode,
        antennaMode: AntennaMode,
        positionOrigin: Origin?,
        live: OwnStatic?,
        record: VesselRecord?,
        manualDims: ShipDimensions,
        manualDraught: Double,
        manualDimsSet: Bool,
        manualDraughtSet: Bool,
        manualPPUOffset: (toBow: Double, toPort: Double)?,
        allowDemoDefault: Bool,
        recordConfirmed: Bool = true
    ) -> Resolved {
        var issues: [String] = []
        var usedRecord = false
        let manualDimSrc: ProfileSource = manualDimsSet ? .manual : .default
        let manualDraftSrc: ProfileSource = manualDraughtSet ? .manual : .default

        // 1. 解析船体尺寸与基础天线位置
        var dims = manualDims
        var dimsSource = manualDimSrc

        func tryPickDims(_ s: OwnStatic?, _ src: ProfileSource) -> Bool {
            guard let d = s?.dims else { return false }
            let bad = sanity(dims: d, draught: nil)
            if !bad.isEmpty { issues += bad.map { "\(src == .ais ? "AIS" : "档案")尺寸可疑：\($0)，未采用" }; return false }
            dims = d; dimsSource = src
            if src == .cached { usedRecord = true }
            return true
        }

        if dimsMode == .manual {
            dims = manualDims
            dimsSource = .manual
            let bad = sanity(dims: dims, draught: nil)
            if !bad.isEmpty { issues += bad.map { "手填尺寸可疑：\($0)，未采用" } }
        } else {
            if !tryPickDims(live, .ais) {
                _ = tryPickDims(record?.aisStatic, .cached)
            }
        }

        // 2. 分离解析天线位置（仅当有有效船体尺寸且位置源不是 VDO 时，支持独立 PPU 偏移）
        var antennaSource = dimsSource
        if dimsMode == .auto, dimsSource == .ais || dimsSource == .cached, positionOrigin != .ownAIS {
            switch antennaMode {
            case .manualPPUOffset:
                if let off = manualPPUOffset {
                    let b = min(dims.length, max(0, off.toBow))
                    let p = min(dims.beam, max(0, off.toPort))
                    dims = ShipDimensions(toBow: b, toStern: dims.length - b, toPort: p, toStarboard: dims.beam - p)
                    antennaSource = .manual
                }
            case .followPositionSource:
                if positionOrigin == .gnss, let savedPPU = record?.customPPUOffset,
                   abs(savedPPU.length - dims.length) < 2, abs(savedPPU.beam - dims.beam) < 2 {
                    dims = savedPPU
                    antennaSource = .cached
                }
            }
        }

        // 3. 解析吃水（自动优先本次 AIS/VSD → 档案历史吃水 → 手填备选）
        var draught: Double? = manualDraught
        var draughtSource = manualDraftSrc

        func tryPickDraught(_ v: Double?, _ src: ProfileSource) -> Bool {
            guard let v else { return false }
            let bad = sanity(dims: nil, draught: v)
            if !bad.isEmpty { issues += bad.map { "\(src == .ais ? "AIS" : "档案")吃水可疑：\($0)，未采用" }; return false }
            draught = v; draughtSource = src; return true
        }

        if draughtMode == .manual {
            let bad = sanity(dims: nil, draught: manualDraught)
            if bad.isEmpty {
                draught = manualDraught
                draughtSource = .manual
            } else {
                draught = nil
                draughtSource = .default
            }
        } else {
            if !tryPickDraught(live?.draughtMetres, .ais) {
                if tryPickDraught(record?.manualDraughtOverride, .manual) {
                    usedRecord = true
                } else if tryPickDraught(record?.aisStatic.draughtMetres, .cached) {
                    usedRecord = true
                } else if !manualDraughtSet || sanity(dims: nil, draught: manualDraught).isEmpty == false {
                    draught = nil
                    draughtSource = .default
                }
            }
        }

        if antennaSource == .cached { usedRecord = true }
        let unconfirmed = !recordConfirmed && usedRecord
        if unconfirmed { issues.append("未收到本船 AIS 确认，当前沿用上次船舶档案的尺寸 / 吃水，换船后请手填或等待本船静态报告") }
        let manualBad = (dimsSource == .manual && !sanity(dims: dims, draught: nil).isEmpty)
        let effectiveDims: ShipDimensions? = ((dimsSource == .default && !allowDemoDefault) || manualBad || !dims.isValid) ? nil : dims
        return Resolved(
            dims: dims,
            effectiveDims: effectiveDims,
            dimsSource: dimsSource,
            antennaSource: antennaSource,
            draught: draught,
            draughtSource: draughtSource,
            issues: issues,
            recordUnconfirmed: unconfirmed
        )
    }
}
