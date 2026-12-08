import Foundation

/// 历史航迹点。
public struct TrackPoint: Codable, Sendable, Equatable {
    public var t: Double
    public var lat: Double
    public var lon: Double
    public var headingDeg: Double?

    public init(t: Double, lat: Double, lon: Double, headingDeg: Double? = nil) {
        self.t = t; self.lat = lat; self.lon = lon; self.headingDeg = headingDeg
    }
}

/// 自适应历史航迹记录器（参考 CaptMate C0034e5.a 与 SEAiq 轨迹管理）：
/// - 距上一点 ≥ 15 m，或 ≥ 3 m 且间隔 ≥ 30 s 才记点（停泊零漂移毛线团）；
/// - 总点数上限 12,000 点（跨段淘汰最旧点）；
/// - 本船 MMSI 变化或单步跳变 > 2 nm 自动开启新段，绝不跨船拉直线；
/// - 支持 4 档年龄渐隐实线与 6 分钟时间圆点抽样。
public struct TrackRecorder: Codable, Sendable, Equatable {
    public static let defaultMaxPoints = 12_000
    public static let jumpSplitMeters = 2.0 * Units.metresPerNauticalMile

    public private(set) var segments: [[TrackPoint]] = []
    public private(set) var currentMMSI: Int?
    public var hours: Int
    public var maxPoints: Int

    public init(hours: Int = 6, maxPoints: Int = defaultMaxPoints, segments: [[TrackPoint]] = [], currentMMSI: Int? = nil) {
        self.hours = hours
        self.maxPoints = maxPoints
        self.segments = segments.filter { !$0.isEmpty }
        self.currentMMSI = currentMMSI
    }

    public var totalPoints: Int { segments.reduce(0) { $0 + $1.count } }

    public mutating func clear() {
        segments.removeAll()
    }

    /// 兼容旧版单段 `[TrackPoint]` 导入。
    public mutating func loadLegacy(_ pts: [TrackPoint], now: Double) {
        segments = pts.isEmpty ? [] : [pts]
        trim(now: now)
    }

    @discardableResult
    public mutating func append(lat: Double, lon: Double, headingDeg: Double? = nil, mmsi: Int? = nil, at now: Double) -> Bool {
        guard hours > 0, lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return false }   // 非有限值不入库（审核 N-49）

        var split = false
        if let m = mmsi {
            if let cur = currentMMSI, cur != m { split = true }
            currentMMSI = m
        }

        if !split, let last = segments.last?.last {
            let d = Geo.distanceMeters(last.lat, last.lon, lat, lon)
            if d > Self.jumpSplitMeters {
                split = true
            } else {
                let dt = now - last.t
                let accept = d >= 15.0 || (d >= 3.0 && dt >= 30.0)
                guard accept else { return false }
            }
        }

        let pt = TrackPoint(t: now, lat: lat, lon: lon, headingDeg: headingDeg)
        if split || segments.isEmpty {
            segments.append([pt])
        } else {
            segments[segments.count - 1].append(pt)
        }
        trim(now: now)
        return true
    }

    public mutating func trim(now: Double) {
        if hours <= 0 {
            segments.removeAll()
            return
        }
        let cutoff = now - Double(hours) * 3600.0
        for i in segments.indices {
            if let firstValid = segments[i].firstIndex(where: { $0.t >= cutoff }) {
                if firstValid > 0 { segments[i].removeFirst(firstValid) }
            } else {
                segments[i].removeAll()
            }
        }
        segments.removeAll { $0.isEmpty }

        var excess = totalPoints - maxPoints
        while excess > 0, !segments.isEmpty {
            if segments[0].count <= excess {
                excess -= segments[0].count
                segments.removeFirst()
            } else {
                segments[0].removeFirst(excess)
                excess = 0
            }
        }
    }

    /// 按 6 分钟（360 s）时间桶抽取圆点，返回标准化年龄 `0`（最旧）到 `1`（最新）。
    public func sixMinuteDots() -> [(point: TrackPoint, progress: Double)] {
        let all = segments.flatMap { $0 }
        guard !all.isEmpty else { return [] }
        let n = max(1, all.count - 1)
        var lastBucket: Int64 = -1
        var out: [(TrackPoint, Double)] = []
        for (i, p) in all.enumerated() {
            let b = Int64(p.t / 360.0)
            if b != lastBucket {
                out.append((p, Double(i) / Double(n)))
                lastBucket = b
            }
        }
        return out
    }

    /// 将多段航迹切分为按时间渐隐的折线块（透明度由 0.25 渐变至 0.85），避免单段内断点拉线。
    public func fadedChunks(chunkSize: Int = 24) -> [(points: [TrackPoint], alpha: Double)] {
        let total = totalPoints
        guard total >= 2 else { return [] }
        var globalIdx = 0
        let denom = Double(max(1, total - 1))
        var out: [(points: [TrackPoint], alpha: Double)] = []
        for seg in segments {
            guard seg.count >= 2 else { globalIdx += seg.count; continue }
            var i = 0
            while i < seg.count - 1 {
                let end = min(seg.count - 1, i + chunkSize)
                let slice = Array(seg[i...end])
                let progress = Double(globalIdx + end) / denom
                let alpha = 0.25 + 0.60 * progress
                out.append((slice, alpha))
                i = end
            }
            globalIdx += seg.count
        }
        return out
    }
}
