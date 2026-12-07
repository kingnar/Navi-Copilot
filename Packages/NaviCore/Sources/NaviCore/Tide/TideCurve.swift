import Foundation

/// 手动输入的实测高低潮（纸质《潮汐表》抄录）。
public struct ManualTidePoint: Codable, Sendable, Equatable, Identifiable {
    public var id = UUID()
    /// 测站当地时间 "HH:mm"
    public var time: String
    public var heightM: Double
    public var isHigh: Bool
    public init(time: String, heightM: Double, isHigh: Bool) { self.time = time; self.heightM = heightM; self.isHigh = isHigh }
    public var hour: Double? {
        let p = time.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]), (0...24).contains(h), (0...59).contains(m) else { return nil }
        return min(24, Double(h) + Double(m) / 60)
    }
}

/// 一天 97 点（每 15 分钟）的潮高曲线，三个来源（离线调和 / 官方 485 站 / 手动潮汐表）统一成它，供曲线、乘潮窗口和 UKC 使用。
public struct TideCurve: Sendable, Equatable {
    public enum Source: String, Sendable { case harmonic = "离线调和", official = "官方实测预报", manual = "手动潮汐表余弦推演" }
    public struct Extreme: Sendable, Equatable { public let hour: Double; public let heightM: Double; public let isHigh: Bool }
    public struct SafeInterval: Sendable, Equatable { public let startHour: Double; public let endHour: Double; public let isFlood: Bool }

    public let source: Source
    public let label: String
    public let benchmark: String?
    public let tzOffsetMin: Int
    /// 潮高不确定度（m）：调和 = 拟合 RMSE；官方 / 手动不给（nil）。
    public let uncertaintyM: Double?
    public let samples: [Double]
    public let extremes: [Extreme]

    public var minM: Double { samples.min() ?? 0 }
    public var maxM: Double { samples.max() ?? 0 }

    public func height(atHour h: Double) -> Double {
        let pos = max(0, min(24, h)) * 4
        let i0 = min(samples.count - 1, Int(pos.rounded(.down))), i1 = min(samples.count - 1, i0 + 1)
        let f = pos - Double(i0)
        return samples[i0] * (1 - f) + samples[i1] * f
    }

    public func isRising(atHour h: Double) -> Bool { height(atHour: min(24, h + 0.15)) >= height(atHour: max(0, h - 0.15)) }

    /// 潮高 ≥ 阈值的连续时段，按涨 / 落切开。
    public func safeIntervals(thresholdM: Double) -> [SafeInterval] {
        var out: [SafeInterval] = [], start: Double?, flood = true
        for i in 0..<samples.count {
            let h = Double(i) * 0.25
            let ok = samples[i] >= thresholdM
            let dh = (samples[min(samples.count - 1, i + 1)] - samples[max(0, i - 1)]) / 0.5
            let f = dh >= -0.03
            if ok {
                if let s = start { if f != flood { out.append(.init(startHour: s, endHour: h, isFlood: flood)); start = h; flood = f } }
                else { start = h; flood = f }
            } else if let s = start { out.append(.init(startHour: s, endHour: max(s, h - 0.25), isFlood: flood)); start = nil }
        }
        if let s = start { out.append(.init(startHour: s, endHour: 24, isFlood: flood)) }
        return out
    }

    // MARK: 构造

    /// 离线调和：`day0Unix` = 测站当地日 0 点的 Unix 秒。
    public static func harmonic(_ s: TideStation, day0Unix: Double) -> TideCurve {
        let samples = (0...96).map { HarmonicTide.predictCm(s, unixSec: day0Unix + Double($0) * 900) / 100 }
        let ex = HarmonicTide.extremes(s, from: day0Unix, to: day0Unix + 86400).map {
            Extreme(hour: ($0.unixSec - day0Unix) / 3600, heightM: $0.heightCm / 100, isHigh: $0.isHigh)
        }
        return TideCurve(source: .harmonic, label: s.portName, benchmark: s.benchmark ?? "当地潮高基准面", tzOffsetMin: s.timezoneOffsetMin ?? 480,
                         uncertaintyM: (s.fitRmseCm ?? 20) / 100, samples: samples, extremes: ex)
    }

    /// 官方逐时潮高（cm）线性插值到 15 分钟；缺测按相邻值线性补，24 时取 23 时值。
    public static func official(_ d: OfficialDayData) -> TideCurve? {
        var v = d.hourlyCm
        guard v.compactMap({ $0 }).count >= 12 else { return nil }
        for i in 0..<v.count where v[i] == nil {
            let prev = (0..<i).reversed().first { v[$0] != nil }, next = ((i + 1)..<v.count).first { v[$0] != nil }
            switch (prev, next) {
            case let (p?, n?): v[i] = v[p]! + (v[n]! - v[p]!) * Double(i - p) / Double(n - p)
            case let (p?, nil): v[i] = v[p]
            case let (nil, n?): v[i] = v[n]
            default: break
            }
        }
        let h = v.map { ($0 ?? 0) / 100 }
        let samples = (0...96).map { i -> Double in
            let t = min(23, Double(i) * 0.25), k = min(22, Int(t)); return h[k] + (h[k + 1] - h[k]) * (t - Double(k))
        }
        let ex = d.extremes.compactMap { e in e.hour.map { Extreme(hour: $0, heightM: e.heightCm / 100, isHigh: e.isHigh) } }
        return TideCurve(source: .official, label: d.portName, benchmark: d.benchmark, tzOffsetMin: d.timezoneOffsetMin ?? 480,
                         uncertaintyM: nil, samples: samples, extremes: ex)
    }

    /// 相邻高低潮之间做半周期余弦插值；首尾按「前一天最后一点 / 后一天第一点」周期外推（只在两端衔接处近似）。
    public static func manual(_ pts: [ManualTidePoint], label: String, tzOffsetMin: Int = 480) -> TideCurve? {
        let p = pts.compactMap { q in q.hour.map { (hour: $0, h: q.heightM, high: q.isHigh) } }.sorted { $0.hour < $1.hour }
        guard p.count >= 2 else { return nil }
        let ext = [(p.last!.hour - 24, p.last!.h)] + p.map { ($0.hour, $0.h) } + [(p.first!.hour + 24, p.first!.h)]
        let samples = (0...96).map { i -> Double in
            let t = Double(i) * 0.25
            for j in 0..<(ext.count - 1) where t >= ext[j].0 && t <= ext[j + 1].0 {
                let dt = max(0.05, ext[j + 1].0 - ext[j].0)
                return (ext[j].1 + ext[j + 1].1) / 2 + (ext[j].1 - ext[j + 1].1) / 2 * cos(.pi * (t - ext[j].0) / dt)
            }
            return p[0].h
        }
        return TideCurve(source: .manual, label: label, benchmark: nil, tzOffsetMin: tzOffsetMin, uncertaintyM: nil, samples: samples,
                         extremes: p.map { Extreme(hour: $0.hour, heightM: $0.h, isHigh: $0.high) })
    }
}
