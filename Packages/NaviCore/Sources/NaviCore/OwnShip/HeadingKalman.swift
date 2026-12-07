import Foundation

/// [ψ, r] 两状态卡尔曼滤波：艏向（°）与转首率（°/s）。按观测的实际时间差预测，适配 VDO 的不等间隔。
/// 默认参数均为未经实测标定的起点（M1.5 实录后重标定）。
public struct HeadingKalman: Sendable {
    public struct Config: Sendable {
        /// 艏向观测噪声标准差（°）。AIS 艏向 1° 量化 → 0.289°，取 0.3°。
        public var headingSigma = 0.3
        /// 过程噪声：偏航角加速度标准差（°/s²），计划区间 0.01–0.03。
        public var yawAccelSigma = 0.02
        /// 初始转首率不确定度（°/s）。
        public var initialRateSigma = 1.0
        public init() {}
    }

    public private(set) var heading: Double = 0     // °，[0,360)
    public private(set) var rate: Double = 0        // °/s，右转为正
    private var p00 = 0.0, p01 = 0.0, p11 = 0.0
    public private(set) var lastTime: Double?
    public private(set) var initialized = false
    public var config: Config

    public init(config: Config = .init()) { self.config = config }

    public var rateDegPerMin: Double { rate * 60 }
    /// 转首率标准差（°/min）。
    public var rateSigmaDegPerMin: Double { max(0, p11).squareRoot() * 60 }
    public var headingSigma: Double { max(0, p00).squareRoot() }

    public mutating func reset() { self = HeadingKalman(config: config) }

    /// 艏向观测（°，0–360）。`t` 为单调时间（秒）。
    public mutating func updateHeading(_ measured: Double, at t: Double) {
        guard measured.isFinite else { return }
        guard initialized, let last = lastTime else {
            heading = Self.wrap(measured); rate = 0
            p00 = config.headingSigma * config.headingSigma; p01 = 0
            p11 = config.initialRateSigma * config.initialRateSigma
            lastTime = t; initialized = true
            return
        }
        guard t >= last else { return }          // 乱序丢弃
        predict(to: t)
        let innovation = Self.wrapSigned(measured - heading)
        let r = config.headingSigma * config.headingSigma
        let s = p00 + r
        let k0 = p00 / s, k1 = p01 / s
        heading = Self.wrap(heading + k0 * innovation)
        rate += k1 * innovation
        let n00 = (1 - k0) * p00
        let n01 = (1 - k0) * p01
        let n11 = p11 - k1 * p01
        p00 = max(0, n00); p01 = n01; p11 = max(0, n11)   // 非 Joseph 形式更新可能出现微小负方差，钳到 0
    }

    /// 转首率直接观测（°/min）。`sigmaDegPerMin` 为该来源的噪声。
    public mutating func updateRate(degPerMin: Double, sigmaDegPerMin: Double, at t: Double) {
        guard initialized, let last = lastTime, degPerMin.isFinite, sigmaDegPerMin.isFinite, sigmaDegPerMin > 0, t >= last else { return }   // 噪声必须为正（审 P14）
        predict(to: t)
        let z = degPerMin / 60
        let r = (sigmaDegPerMin / 60) * (sigmaDegPerMin / 60)
        let s = p11 + r
        let k0 = p01 / s, k1 = p11 / s
        let innovation = z - rate
        heading = Self.wrap(heading + k0 * innovation)
        rate += k1 * innovation
        let n00 = p00 - k0 * p01
        let n01 = (1 - k1) * p01
        let n11 = (1 - k1) * p11
        p00 = max(0, n00); p01 = n01; p11 = max(0, n11)
    }

    /// 外推到 `t` 的艏向（不改变内部状态）。
    public func headingExtrapolated(to t: Double) -> Double {
        guard let last = lastTime else { return heading }
        return Self.wrap(heading + rate * max(0, t - last))
    }

    private mutating func predict(to t: Double) {
        guard let last = lastTime, t > last else { lastTime = lastTime ?? t; return }
        let dt = t - last
        heading = Self.wrap(heading + rate * dt)
        let q = config.yawAccelSigma * config.yawAccelSigma
        let n00 = p00 + 2 * dt * p01 + dt * dt * p11 + q * dt * dt * dt * dt / 4
        let n01 = p01 + dt * p11 + q * dt * dt * dt / 2
        let n11 = p11 + q * dt * dt
        p00 = n00; p01 = n01; p11 = n11
        lastTime = t
    }

    public static func wrap(_ deg: Double) -> Double {
        let r = deg.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }
    public static func wrapSigned(_ deg: Double) -> Double {
        var r = wrap(deg)
        if r > 180 { r -= 360 }
        return r
    }
}
