import Foundation

/// 预测校核：把「N 秒前对现在的预测」与「现在的实际位置 / 艏向」比较，给出近期平均误差，
/// 用来判断当前 ROT / 艏向 / 航速质量（AIS 级数据下尤其有用）。参数为未经实录标定的默认值，见 SPEC §4.2。
///
/// 规则：每 5 s 记一次预测（仅在 SOG ≥ 0.3 kn 或 |ROT| ≥ 2°/min、艏向有效时）；到期后 3 s 内与实际比较，
/// 超过 3 s 才到的作废；保留最近 60 条误差；数据过期（`valid == false`）时暂停并清空待比对项，不拿旧值比。
public struct PredictionCheck: Sendable {
    public static let sampleInterval = 5.0, tolerance = 3.0, maxErrors = 60, minSamples = 3
    public static let minSogKnots = 0.3, minRotDegPerMin = 2.0

    public struct Summary: Sendable, Equatable {
        public var horizon: Double
        public var count: Int
        public var meanPositionError: Double   // m
        public var meanHeadingError: Double    // °
    }

    private struct Pending: Sendable { var dueAt: Double; var lat: Double; var lon: Double; var heading: Double }

    public let horizon: Double
    private var pending: [Pending] = []
    private var nextSampleAt = -Double.infinity
    private var posErrors: [Double] = []
    private var hdgErrors: [Double] = []

    public init(horizon: Double = 30) { self.horizon = horizon }

    public mutating func reset() { pending = []; posErrors = []; hdgErrors = []; nextSampleAt = -.infinity }

    /// `now` 为单调时钟秒。`valid` = 位置 / 速度 / 艏向均新鲜；无效时只清空待比对项（已有误差统计保留）。
    public mutating func update(now: Double, lat: Double, lon: Double, sogKnots: Double, cogDeg: Double,
                                headingDeg: Double?, rotDegPerMin: Double?, valid: Bool) {
        // 1. 比对到期项
        while let p = pending.first, p.dueAt <= now {
            pending.removeFirst()
            guard valid, let h = headingDeg, now - p.dueAt <= Self.tolerance else { continue }
            let e = LocalFrame(lat0: p.lat, lon0: p.lon).toENU(lat: lat, lon: lon).length
            var dh = (h - p.heading).truncatingRemainder(dividingBy: 360)
            if dh > 180 { dh -= 360 } else if dh < -180 { dh += 360 }
            posErrors.append(e); hdgErrors.append(abs(dh))
            if posErrors.count > Self.maxErrors { posErrors.removeFirst(); hdgErrors.removeFirst() }
        }
        guard valid, let h = headingDeg else { pending = []; return }
        // 2. 按间隔记新预测
        guard now >= nextSampleAt else { return }
        nextSampleAt = now + Self.sampleInterval
        guard sogKnots >= Self.minSogKnots || abs(rotDegPerMin ?? 0) >= Self.minRotDegPerMin else { return }
        let kin = ShipKinematics(sogKnots: sogKnots, cogDeg: cogDeg, headingDeg: h, rotDegPerMin: rotDegPerMin)
        let d = kin.displacement(after: horizon)
        let ll = LocalFrame(lat0: lat, lon0: lon).toLatLon(d)
        pending.append(Pending(dueAt: now + horizon, lat: ll.lat, lon: ll.lon, heading: kin.heading(after: horizon)))
    }

    /// 样本不足 3 条返回 nil（界面显示「采集中」）。
    public var summary: Summary? {
        guard posErrors.count >= Self.minSamples else { return nil }
        let n = Double(posErrors.count)
        return Summary(horizon: horizon, count: posErrors.count, meanPositionError: posErrors.reduce(0, +) / n, meanHeadingError: hdgErrors.reduce(0, +) / n)
    }
    public var collecting: Bool { summary == nil }
}
