import Foundation

/// 记录文件的一行：`<单调秒>\t<UTC ISO8601>\t<来源>\t<原始语句>`。原始语句原样保存（含校验和错误的行），回放逐行一致。
public struct RecordLine: Equatable, Sendable {
    public var monotonic: Double
    public var utc: String
    public var source: String
    public var raw: String

    public init(monotonic: Double, utc: String, source: String, raw: String) {
        self.monotonic = monotonic; self.utc = utc; self.source = source; self.raw = raw
    }

    public func encoded() -> String {
        // 来源与原始语句里的制表符 / 换行会破坏格式，写入前替换为空格。
        func clean(_ s: String) -> String { s.map { $0 == "\t" || $0 == "\n" || $0 == "\r" ? " " : $0 }.reduce(into: "") { $0.append($1) } }
        return "\(String(format: "%.3f", monotonic))\t\(utc)\t\(clean(source))\t\(clean(raw))"
    }

    public static func decode(_ line: String) -> RecordLine? {
        let parts = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4, let t = Double(parts[0]) else { return nil }
        return RecordLine(monotonic: t, utc: String(parts[1]), source: String(parts[2]), raw: String(parts[3]))
    }
}

public enum Recording {
    public static func parse(_ text: String) -> (lines: [RecordLine], skipped: Int) {
        var out: [RecordLine] = []; var skipped = 0
        for l in text.split(whereSeparator: \.isNewline) {
            if l.hasPrefix("#") { continue }
            if let r = RecordLine.decode(String(l)) { out.append(r) } else { skipped += 1 }
        }
        return (out, skipped)
    }
}

/// 回放调度：把记录行按原始间隔（可倍速）转成「相对起点的投递时间」。纯计算，不睡眠，便于测试。
public struct ReplaySchedule: Sendable {
    public struct Item: Equatable, Sendable { public let at: Double; public let line: RecordLine }
    public let items: [Item]

    /// `speed` > 0。相邻行间隔超过 `maxGap`（秒，回放时间）时压缩为 `maxGap`，避免长停顿。
    public init(lines: [RecordLine], speed: Double = 1, maxGap: Double = 5) {
        precondition(speed > 0)
        var out: [Item] = []
        var clock = 0.0
        var prev: Double?
        for l in lines {
            if let p = prev { clock += min(max(0, l.monotonic - p) / speed, maxGap) }
            out.append(Item(at: clock, line: l))
            prev = l.monotonic
        }
        items = out
    }
}

// MARK: - 多格式日志解析（本项目 .nmealog / CaptMate 式毫秒时间戳 / 纯 NMEA 文本）

/// 日志文件格式。
public enum RecordingFormat: String, Sendable, Equatable {
    /// 本项目：`单调秒\tUTC\t来源\t原始语句`。
    case naviLog
    /// 常见第三方：`<epoch 毫秒>\t<来源>\t<原始语句>`。
    case epochMillisLog
    /// 无时间戳的纯 NMEA 文本：回放时按定位语句（GGA/RMC/GLL）每句 +1 s 合成时间。
    case plainNMEA
    case unknown
}

public struct ParsedRecording: Sendable, Equatable {
    public var lines: [RecordLine]
    public var format: RecordingFormat
    public var skipped: Int
    /// 记录首末行的单调秒差（秒）。
    public var duration: Double { guard let f = lines.first, let l = lines.last else { return 0 }; return max(0, l.monotonic - f.monotonic) }
    /// 首行 UTC（若文件带 UTC 或毫秒时间戳）。
    public var startUTC: Date?
}

extension Recording {
    /// 自动识别格式并解析。无法识别的行计入 `skipped`，`#` 开头为注释。
    public static func parseAny(_ text: String) -> ParsedRecording {
        let rows = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.hasPrefix("#") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !rows.isEmpty else { return ParsedRecording(lines: [], format: .unknown, skipped: 0, startUTC: nil) }

        // 取前 20 行投票决定格式
        var votes: [RecordingFormat: Int] = [:]
        for r in rows.prefix(20) { votes[detectFormat(of: r), default: 0] += 1 }
        let format = votes.filter { $0.key != .unknown }.max { $0.value < $1.value }?.key ?? .unknown

        switch format {
        case .naviLog:
            var out: [RecordLine] = []; var skipped = 0
            for r in rows { if let l = RecordLine.decode(r) { out.append(l) } else { skipped += 1 } }
            return ParsedRecording(lines: out, format: .naviLog, skipped: skipped, startUTC: out.first.flatMap { parseISO($0.utc) })

        case .epochMillisLog:
            var out: [RecordLine] = []; var skipped = 0
            var base: Double?
            let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]   // 循环外创建一次（审核 C-16）
            for r in rows {
                guard let (ms, src, raw) = decodeEpochMillis(r) else { skipped += 1; continue }
                if base == nil { base = ms }
                out.append(RecordLine(monotonic: (ms - (base ?? ms)) / 1000, utc: iso.string(from: Date(timeIntervalSince1970: ms / 1000)), source: src, raw: raw))
            }
            return ParsedRecording(lines: out, format: .epochMillisLog, skipped: skipped, startUTC: base.map { Date(timeIntervalSince1970: $0 / 1000) })

        case .plainNMEA:
            var out: [RecordLine] = []; var skipped = 0
            var clock = 0.0
            for r in rows {
                let t = r.trimmingCharacters(in: .whitespaces)
                guard looksLikeNMEA(t) else { skipped += 1; continue }
                out.append(RecordLine(monotonic: clock, utc: "", source: "file", raw: t))
                if isPositionFix(t) { clock += 1.0 }
            }
            return ParsedRecording(lines: out, format: .plainNMEA, skipped: skipped, startUTC: nil)

        case .unknown:
            return ParsedRecording(lines: [], format: .unknown, skipped: rows.count, startUTC: nil)
        }
    }

    static func detectFormat(of row: String) -> RecordingFormat {
        if RecordLine.decode(row) != nil { return .naviLog }
        if decodeEpochMillis(row) != nil { return .epochMillisLog }
        if looksLikeNMEA(row.trimmingCharacters(in: .whitespaces)) { return .plainNMEA }
        return .unknown
    }

    /// `<epoch ms>\t<source>\t<raw>`；毫秒须为 ≥ 10 位整数（排除短数字误判），原始语句须形如 NMEA。
    static func decodeEpochMillis(_ row: String) -> (ms: Double, source: String, raw: String)? {
        let parts = row.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count >= 10, parts[0].allSatisfy(\.isNumber),
              let ms = Double(parts[0]) else { return nil }
        let raw = String(parts[2]).trimmingCharacters(in: .whitespaces)
        guard looksLikeNMEA(raw) else { return nil }
        return (ms, String(parts[1]), raw)
    }

    static func looksLikeNMEA(_ s: String) -> Bool {
        guard let f = s.first, f == "$" || f == "!" else { return false }
        return s.count >= 6
    }

    /// GGA / RMC / GLL 视为 1 Hz 定位帧（对标 CaptMate 无时间戳文本的合成时基）。
    static func isPositionFix(_ s: String) -> Bool {
        guard s.count >= 6 else { return false }
        let t = s.dropFirst(3).prefix(3)
        return t == "GGA" || t == "RMC" || t == "GLL"
    }

    static func parseISO(_ s: String) -> Date? {
        let a = ISO8601DateFormatter(); a.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = a.date(from: s) { return d }
        let b = ISO8601DateFormatter(); b.formatOptions = [.withInternetDateTime]
        return b.date(from: s)
    }
}

// MARK: - 文件首尾摘要（不必整读）

public struct RecordingSummary: Sendable, Equatable {
    public var format: RecordingFormat
    public var firstUTC: Date?
    public var lastUTC: Date?
    public var durationSeconds: Double?
    public var byteCount: Int

    /// 只看文件头 / 尾各至多 `window` 字节（默认 8 KiB）推算起止时间与时长（对标 CaptMate 的末尾反查）。
    public static func summarize(head: String, tail: String, byteCount: Int) -> RecordingSummary {
        let h = Recording.parseAny(head)
        // 尾部首行可能被截断，丢弃第一行后再解析
        var tailRows = tail.split(whereSeparator: \.isNewline).map(String.init)
        if byteCount > (head.utf8.count + tail.utf8.count), !tailRows.isEmpty { tailRows.removeFirst() }
        let t = Recording.parseAny(tailRows.joined(separator: "\n"))
        var lastUTC: Date?
        var dur: Double?
        switch h.format {
        case .naviLog:
            lastUTC = t.lines.last.flatMap { Recording.parseISO($0.utc) }
            if let f = h.lines.first?.monotonic, let l = t.lines.last?.monotonic ?? h.lines.last?.monotonic { dur = max(0, l - f) }
        case .epochMillisLog:
            // 尾部相对基准已重置，须用 UTC 差
            if let l = t.lines.last, let d = Recording.parseISO(l.utc) { lastUTC = d }
            if let f = h.startUTC, let l = lastUTC { dur = max(0, l.timeIntervalSince(f)) }
        case .plainNMEA, .unknown:
            dur = nil   // 纯文本无时间戳，打开时全量解析再得时长
        }
        return RecordingSummary(format: h.format, firstUTC: h.startUTC, lastUTC: lastUTC, durationSeconds: dur, byteCount: byteCount)
    }
}

// MARK: - 回放游标（纯计算，不睡眠）

/// 回放节拍：相邻行间隔 / 倍速，单步睡眠硬上限 2 s（录制中途断流不得把回放卡死）。
public struct ReplayCursor: Sendable, Equatable {
    public static let speedRange: ClosedRange<Double> = 0.1...10
    public static let maxSleepSeconds = 2.0
    /// seek 后回灌的预滚时长（秒）：把目标时刻前一段数据快速注入，让滤波器与目标库预热。
    public static let preRollSeconds = 60.0

    public private(set) var index = 0
    public let times: [Double]
    public var speed: Double { didSet { speed = Self.clampSpeed(speed) } }

    public init(times: [Double], speed: Double = 1) {
        self.times = times
        self.speed = Self.clampSpeed(speed)
    }

    public static func clampSpeed(_ s: Double) -> Double { min(speedRange.upperBound, max(speedRange.lowerBound, s.isFinite ? s : 1)) }

    public var count: Int { times.count }
    public var isFinished: Bool { index >= times.count }
    public var progress: Double { times.count <= 1 ? 0 : Double(min(index, times.count - 1)) / Double(times.count - 1) }
    public var totalSeconds: Double { (times.last ?? 0) - (times.first ?? 0) }
    /// 当前位置相对起点的已播秒数（按日志时间，不受倍速影响）。
    public var elapsedSeconds: Double { guard !times.isEmpty else { return 0 }; return times[min(index, times.count - 1)] - times[0] }

    /// 查看下一行（不前进）：返回（行下标，播放前应睡眠的秒数）。已结束返回 nil。
    /// 播放循环用「先 peek、睡完再 advance」，暂停 / 拖拽 / 变速取消睡眠时游标不需回滚，也就不会与 seek 竞争。
    public func peek() -> (index: Int, sleep: Double)? {
        guard index < times.count else { return nil }
        let i = index
        let dt = i == 0 ? 0 : max(0, times[i] - times[i - 1])
        return (i, min(Self.maxSleepSeconds, dt / speed))
    }

    public mutating func advance() { if index < times.count { index += 1 } }

    /// 取出下一行并前进（= peek + advance）。
    public mutating func next() -> (index: Int, sleep: Double)? {
        guard let s = peek() else { return nil }
        advance()
        return s
    }

    /// 跳到「日志时间轴」上 fraction∈[0,1] 的位置（按时间而非行号，二分查找）；返回预滚起点行下标与目标行下标。
    public mutating func seek(fraction: Double) -> (preRollStart: Int, target: Int) {
        guard !times.isEmpty else { return (0, 0) }
        let f = min(1, max(0, fraction.isFinite ? fraction : 0))
        let targetTime = times[0] + f * totalSeconds
        let target = Self.lowerBound(times, targetTime)
        let start = Self.lowerBound(times, times[min(target, times.count - 1)] - Self.preRollSeconds)
        index = start
        return (start, min(target, times.count - 1))
    }

    /// 第一个 ≥ value 的下标（全部更小则返回 count）。`times` 单调不减。
    static func lowerBound(_ a: [Double], _ value: Double) -> Int {
        var lo = 0, hi = a.count
        while lo < hi { let mid = (lo + hi) / 2; if a[mid] < value { lo = mid + 1 } else { hi = mid } }
        return lo
    }

    /// 直接把游标放到某行（预滚结束后继续正常播放用）。
    public mutating func jump(to i: Int) { index = max(0, min(times.count, i)) }
}
