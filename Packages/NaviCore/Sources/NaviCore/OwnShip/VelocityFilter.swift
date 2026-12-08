import Foundation

/// 速度矢量滤波（参考 CaptMate C0034e5.b 思路，净室实现）：
/// 1) 东/北速度分量 `(vE, vN)`（单位：kn）两步尖峰剔除：单帧跳变 > 1.5 kn 暂存，下一帧偏差 ≤ 0.6 kn 才采纳；
/// 2) 一阶指数低通滤波（默认 τ = 1.5 s，dt > 5 s 重置；τ ≤ 0 关闭）；
/// 3) 低速（SOG < 0.15 kn）保持上一次有效 COG，防止静止时航向乱跳。
public struct VelocityFilter: Sendable {
    public var tauSeconds: Double
    public var spikeThresholdKnots: Double
    public var confirmDeltaKnots: Double
    public var minCogHoldKnots: Double

    private var filteredVE: Double?
    private var filteredVN: Double?
    private var lastTime: Double?
    private var pending: (vE: Double, vN: Double)?
    private var lastValidCogDeg: Double?

    public init(tauSeconds: Double = 1.5, spikeThresholdKnots: Double = 1.5, confirmDeltaKnots: Double = 0.6, minCogHoldKnots: Double = 0.15) {
        self.tauSeconds = tauSeconds
        self.spikeThresholdKnots = spikeThresholdKnots
        self.confirmDeltaKnots = confirmDeltaKnots
        self.minCogHoldKnots = minCogHoldKnots
    }

    public mutating func reset() {
        filteredVE = nil; filteredVN = nil; lastTime = nil; pending = nil; lastValidCogDeg = nil
    }

    /// 喂入实测 (SOG, COG)，返回滤波后的 (SOG, COG)。
    public mutating func update(sogKnots: Double?, cogDeg: Double?, at t: Double) -> (sogKnots: Double?, cogDeg: Double?) {
        guard let sog = sogKnots else { return (nil, cogDeg ?? lastValidCogDeg) }
        // COG 缺失且从无有效历史：只回 SOG，不伪造 000°（审核 N-41）
        guard let cog = cogDeg ?? lastValidCogDeg else { return (sog, nil) }
        let rad = cog * .pi / 180
        let rawVE = sog * sin(rad)
        let rawVN = sog * cos(rad)

        guard let prevVE = filteredVE, let prevVN = filteredVN, let prevT = lastTime else {
            filteredVE = rawVE; filteredVN = rawVN; lastTime = t
            if sog >= minCogHoldKnots, cogDeg != nil { lastValidCogDeg = Self.normDeg(cog) }
            return (sog, sog >= minCogHoldKnots ? Self.normDeg(cog) : lastValidCogDeg)
        }

        let dt = t - prevT
        if dt > 5.0 || dt < 0 {
            // 长间隔断流或回拨后直接重置，不误判为尖峰
            pending = nil
            filteredVE = rawVE; filteredVN = rawVN; lastTime = t
            if sog >= minCogHoldKnots, cogDeg != nil { lastValidCogDeg = Self.normDeg(cog) }
            return (sog, sog >= minCogHoldKnots ? Self.normDeg(cog) : lastValidCogDeg)
        }

        let jump = hypot(rawVE - prevVE, rawVN - prevVN)
        var acceptedVE = rawVE
        var acceptedVN = rawVN
        if jump > spikeThresholdKnots {
            if let p = pending, hypot(rawVE - p.vE, rawVN - p.vN) <= confirmDeltaKnots {
                pending = nil
            } else {
                pending = (rawVE, rawVN)
                acceptedVE = prevVE
                acceptedVN = prevVN
            }
        } else {
            pending = nil
        }

        let outVE: Double
        let outVN: Double
        if tauSeconds > 0, dt > 0 {
            let alpha = 1.0 - exp(-dt / tauSeconds)
            outVE = prevVE + alpha * (acceptedVE - prevVE)
            outVN = prevVN + alpha * (acceptedVN - prevVN)
        } else {
            outVE = acceptedVE
            outVN = acceptedVN
        }

        filteredVE = outVE
        filteredVN = outVN
        lastTime = t

        let outSog = hypot(outVE, outVN)
        let outCog: Double?
        if outSog >= minCogHoldKnots {
            let c = Self.normDeg(atan2(outVE, outVN) * 180 / .pi)
            lastValidCogDeg = c
            outCog = c
        } else {
            outCog = lastValidCogDeg ?? cogDeg.map(Self.normDeg)
        }
        return (outSog, outCog)
    }

    private static func normDeg(_ d: Double) -> Double {
        var x = d.truncatingRemainder(dividingBy: 360)
        if x < 0 { x += 360 }
        return x
    }
}

/// 纯位置流（GGA / GLL，无 RMC/VTG）的最小二乘速度兜底推算器。
/// 保留最近 12 s（最多 60 点）的位置样本，跨度 ≥ 3 s 且点数 ≥ 5 时做局部 ENU 线性回归。
public struct PositionVelocityOLS: Sendable {
    public var windowSeconds = 12.0
    public var minSamples = 5
    public var minSpanSeconds = 3.0
    public var maxSamples = 60

    private var samples: [(t: Double, lat: Double, lon: Double)] = []

    public init() {}

    public mutating func add(lat: Double, lon: Double, at t: Double) {
        if let last = samples.last, t < last.t { samples.removeAll() }
        samples.append((t, lat, lon))
        trim(at: t)
    }

    public mutating func reset() { samples.removeAll() }

    private mutating func trim(at now: Double) {
        samples.removeAll { now - $0.t > windowSeconds }
        if samples.count > maxSamples {
            samples.removeFirst(samples.count - maxSamples)
        }
    }

    public func estimate(at now: Double) -> (sogKnots: Double, cogTrue: Double)? {
        let valid = samples.filter { now - $0.t <= windowSeconds }
        guard valid.count >= minSamples, let first = valid.first, let last = valid.last else { return nil }
        let span = last.t - first.t
        guard span >= minSpanSeconds else { return nil }

        let frame = LocalFrame(lat0: first.lat, lon0: first.lon)
        let pts = valid.map { s -> (t: Double, e: Double, n: Double) in
            let p = frame.toENU(lat: s.lat, lon: s.lon)
            return (s.t - first.t, p.e, p.n)
        }
        let n = Double(pts.count)
        let tm = pts.reduce(0.0) { $0 + $1.t } / n
        let em = pts.reduce(0.0) { $0 + $1.e } / n
        let nm = pts.reduce(0.0) { $0 + $1.n } / n
        let sxx = pts.reduce(0.0) { $0 + ($1.t - tm) * ($1.t - tm) }
        guard sxx > 1e-6 else { return nil }
        let ve = pts.reduce(0.0) { $0 + ($1.t - tm) * ($1.e - em) } / sxx
        let vn = pts.reduce(0.0) { $0 + ($1.t - tm) * ($1.n - nm) } / sxx
        let speedMps = hypot(ve, vn)
        let sog = speedMps / Units.mpsPerKnot
        var cog = atan2(ve, vn) * 180 / .pi
        if cog < 0 { cog += 360 }
        return (sog, cog)
    }
}
