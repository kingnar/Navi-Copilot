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
