import Foundation

/// 终端 ROT 零偏校核：稳向航行时，用 VDO 艏向的长窗回归斜率与终端 ROT 均值比对。
/// 「通过」须同时满足四项收敛条件（SPEC §审 P08）：窗口时长、窗口内最大转首量、最少样本数、零偏估计置信区间宽度。
/// 阈值为默认值，M1.5 实录后标定。1° 量化下艏向误差不是白噪声：残差标准差不低于量化下限 0.289°。
public struct RotBiasCheck: Sendable {
    public struct Config: Sendable {
        public var windowSeconds = 120.0
        public var maxTurnDeg = 10.0
        public var minSamples = 8
        public var maxCIHalfWidth = 0.5      // °/min，95%
        public var biasTolerance = 1.0       // °/min，超过则提示去设备重新标定
        public init() {}
    }
    public enum Result: Sendable, Equatable {
        case collecting([String])
        case converged(bias: Double, ciHalfWidth: Double, withinTolerance: Bool)
    }

    public var config: Config
    private var heading: [(t: Double, h: Double)] = []   // 已展开（连续）的艏向
    private var rot: [(t: Double, r: Double)] = []

    public init(config: Config = .init()) { self.config = config }

    public mutating func addHeading(_ h: Double, at t: Double) {
        var v = h
        if let last = heading.last { v = last.h + Self.wrap(h - last.h) }
        heading.append((t, v)); trim(t)
    }
    public mutating func addROT(_ r: Double, at t: Double) { rot.append((t, r)); trim(t) }
    public mutating func reset() { heading = []; rot = [] }

    private mutating func trim(_ t: Double) {
        // 保留 2× 窗口，评估时再取最近一个窗口
        heading.removeAll { t - $0.t > 2 * config.windowSeconds }
        rot.removeAll { t - $0.t > 2 * config.windowSeconds }
    }
    private static func wrap(_ d: Double) -> Double { var x = d.truncatingRemainder(dividingBy: 360); if x > 180 { x -= 360 }; if x < -180 { x += 360 }; return x }

    public func evaluate(at now: Double) -> Result {
        let w = config.windowSeconds
        let hs = heading.filter { now - $0.t <= w }, rs = rot.filter { now - $0.t <= w }
        var why: [String] = []
        let span = (hs.last?.t ?? 0) - (hs.first?.t ?? 0)
        if span < 0.9 * w { why.append("窗口不足（\(Int(span)) / \(Int(w)) s）") }
        // 终端 ROT 也须覆盖窗口（否则 1 s 的均值会去减 120 s 的斜率）（审 P14）
        let rSpan = (rs.last?.t ?? 0) - (rs.first?.t ?? 0)
        if rSpan < 0.9 * w { why.append("ROT 窗口不足（\(Int(rSpan)) / \(Int(w)) s）") }
        if let mn = hs.map(\.h).min(), let mx = hs.map(\.h).max(), mx - mn > config.maxTurnDeg {
            why.append(String(format: "转首过大（%.0f° > %.0f°），需稳向", mx - mn, config.maxTurnDeg))
        }
        if hs.count < config.minSamples || rs.count < config.minSamples { why.append("样本不足（VDO \(hs.count)，ROT \(rs.count)，各需 ≥\(config.minSamples)）") }
        guard hs.count >= 3, rs.count >= 2 else { return .collecting(why.isEmpty ? ["无数据"] : why) }

        // 艏向对时间的最小二乘斜率（°/s）
        let tm = hs.map(\.t).reduce(0, +) / Double(hs.count), hm = hs.map(\.h).reduce(0, +) / Double(hs.count)
        let sxx = hs.reduce(0) { $0 + ($1.t - tm) * ($1.t - tm) }
        guard sxx > 0 else { return .collecting(why + ["时间跨度为零"]) }
        let slope = hs.reduce(0) { $0 + ($1.t - tm) * ($1.h - hm) } / sxx
        let resid = hs.reduce(0) { let e = $1.h - (hm + slope * ($1.t - tm)); return $0 + e * e }
        let s = max((resid / Double(hs.count - 2 > 0 ? hs.count - 2 : 1)).squareRoot(), 1.0 / 12.0.squareRoot())
        let slopeSE = s / sxx.squareRoot() * 60                    // °/min
        let rm = rs.map(\.r).reduce(0, +) / Double(rs.count)
        let rv = rs.reduce(0) { $0 + ($1.r - rm) * ($1.r - rm) } / Double(max(1, rs.count - 1))
        let nEff = Double(max(1, min(rs.count, Int(rSpan / 2))))   // 高频采样自相关：约每 2 s 一个独立样本
        let rotSE = (rv / nEff).squareRoot()
        let half = 1.96 * (slopeSE * slopeSE + rotSE * rotSE).squareRoot()
        if half > config.maxCIHalfWidth { why.append(String(format: "置信区间过宽（±%.2f > ±%.2f °/min）", half, config.maxCIHalfWidth)) }
        guard why.isEmpty else { return .collecting(why) }
        let bias = rm - slope * 60
        return .converged(bias: bias, ciHalfWidth: half, withinTolerance: abs(bias) <= config.biasTolerance)
    }
}
