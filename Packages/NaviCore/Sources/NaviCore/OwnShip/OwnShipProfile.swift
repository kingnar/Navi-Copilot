import Foundation

/// 本船尺寸 / 吃水的取值模式：自动（默认，取船上 AIS 的静态报告）或手动（用户手填）。
public enum ProfileMode: String, Sendable, CaseIterable { case auto, manual }

/// 取值来源，用于界面角标。
public enum ProfileSource: String, Sendable, Equatable {
    case ais       // 本次连接收到的本船类型 5 / 24
    case cached    // 该 MMSI 上次收到的缓存
    case manual    // 用户手填
    case `default` // 从未设置过的内置演示值（不可当实船数据）
}

/// 本船尺寸与吃水的有效值解析。纯逻辑：手填值与自动值分开存放，自动模式下手填值不会被覆盖。
public enum OwnShipProfile {
    public struct Resolved: Sendable, Equatable {
        public var dims: ShipDimensions
        public var dimsSource: ProfileSource
        public var draught: Double?
        public var draughtSource: ProfileSource
        /// 自动值未通过合理性检查时的说明（此时该值不被采用）。
        public var issues: [String]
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

    /// - Parameters:
    ///   - live: 本次连接收到的本船静态报告；cached: 该 MMSI 的缓存。
    ///   - manualDims / manualDraught: 用户手填值；`manualSet` 为 false 表示从未手填（取内置演示值）。
    public static func resolve(mode: ProfileMode, live: OwnStatic?, cached: OwnStatic?,
                               manualDims: ShipDimensions, manualDraught: Double, manualSet: Bool) -> Resolved {
        let manualSrc: ProfileSource = manualSet ? .manual : .default
        if mode == .manual {
            return Resolved(dims: manualDims, dimsSource: .manual, draught: manualDraught, draughtSource: .manual, issues: [])
        }
        var issues: [String] = []
        var dims = manualDims, dimsSource = manualSrc
        var dr: Double? = manualDraught, drSource = manualSrc

        func pickDims(_ s: OwnStatic?, _ src: ProfileSource) -> Bool {
            guard let d = s?.dims else { return false }
            let bad = sanity(dims: d, draught: nil)
            if !bad.isEmpty { issues += bad.map { "\(src == .ais ? "AIS" : "缓存")尺寸可疑：\($0)，未采用" }; return false }
            dims = d; dimsSource = src; return true
        }
        func pickDraught(_ s: OwnStatic?, _ src: ProfileSource) -> Bool {
            guard let v = s?.draughtMetres else { return false }
            let bad = sanity(dims: nil, draught: v)
            if !bad.isEmpty { issues += bad.map { "\(src == .ais ? "AIS" : "缓存")吃水可疑：\($0)，未采用" }; return false }
            dr = v; drSource = src; return true
        }
        if !pickDims(live, .ais) { _ = pickDims(cached, .cached) }
        if !pickDraught(live, .ais) { _ = pickDraught(cached, .cached) }
        return Resolved(dims: dims, dimsSource: dimsSource, draught: dr, draughtSource: drSource, issues: issues)
    }
}
