import Foundation

/// 图形层 ROT 一阶指数平滑器（τ = 3.0 s）+ 施密特迟滞转首状态机（进入 2.0 °/min，退出 1.5 °/min）。
public struct RotSmoother: Sendable {
    public var tauSeconds: Double
    public var maxAgeSeconds: Double
    public var enterDegPerMin: Double
    public var exitDegPerMin: Double

    public private(set) var smoothedDegPerMin: Double = 0
    public private(set) var isTurning = false
    private var lastUpdateAt: Double?

    public init(tauSeconds: Double = 3.0, maxAgeSeconds: Double = 15.0, enterDegPerMin: Double = 2.0, exitDegPerMin: Double = 1.5) {
        self.tauSeconds = tauSeconds
        self.maxAgeSeconds = maxAgeSeconds
        self.enterDegPerMin = enterDegPerMin
        self.exitDegPerMin = exitDegPerMin
    }

    public mutating func reset() {
        smoothedDegPerMin = 0
        isTurning = false
        lastUpdateAt = nil
    }

    /// 喂入原始 ROT 与其观测时龄，返回平滑后的 ROT（°/min）；过期或无值时归零。
    @discardableResult
    public mutating func update(rawRotDegPerMin: Double?, ageSeconds: Double?, at now: Double) -> Double {
        guard let raw = rawRotDegPerMin, let age = ageSeconds, age <= maxAgeSeconds else {
            smoothedDegPerMin = 0
            isTurning = false
            lastUpdateAt = now
            return 0
        }
        if let prevT = lastUpdateAt {
            let dt = now - prevT
            if dt > 5.0 || dt <= 0 || tauSeconds <= 0 {
                smoothedDegPerMin = raw
            } else {
                let alpha = 1.0 - exp(-dt / tauSeconds)
                smoothedDegPerMin += alpha * (raw - smoothedDegPerMin)
            }
        } else {
            smoothedDegPerMin = raw
        }
        lastUpdateAt = now

        let mag = abs(smoothedDegPerMin)
        if isTurning {
            if mag <= exitDegPerMin { isTurning = false }
        } else {
            if mag >= enterDegPerMin { isTurning = true }
        }
        return smoothedDegPerMin
    }
}

/// 仅用于海图渲染的帧间有界平滑外推（≤ 2.5 s），不改变靠泊仪表数字与 CPA 告警。
public enum DisplayExtrapolator {
    public static let defaultMaxSeconds = 2.5

    public static func extrapolate(lat: Double, lon: Double, sogKnots: Double, cogDeg: Double, headingDeg: Double?,
                                   rotDegPerMin: Double?, ageSeconds: Double, maxSeconds: Double = defaultMaxSeconds)
    -> (lat: Double, lon: Double, headingDeg: Double?) {
        let dt = min(max(0, ageSeconds), maxSeconds)
        guard dt > 0.01 else { return (lat, lon, headingDeg) }
        let psi = headingDeg ?? cogDeg
        let kin = ShipKinematics(sogKnots: sogKnots, cogDeg: cogDeg, headingDeg: psi, rotDegPerMin: rotDegPerMin)
        let disp = kin.displacement(after: dt)
        let frame = LocalFrame(lat0: lat, lon0: lon)
        let moved = frame.toLatLon(disp)
        let nextHdg: Double? = headingDeg.map { _ in
            var h = kin.heading(after: dt).truncatingRemainder(dividingBy: 360)
            if h < 0 { h += 360 }
            return h
        }
        return (moved.lat, moved.lon, nextHdg)
    }
}
