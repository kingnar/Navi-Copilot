import Foundation

/// 把字节流切成语句行。按 CR/LF 切，并在每个 `$` / `!` 之前强制断开（允许黏连）。
/// 未收到结束符的尾部留在缓冲里，直到下一次 `feed` 或 `flush()`。
public struct LineFramer: Sendable {
    public static let maxLineLength = 1024
    private var current: [UInt8] = []
    public private(set) var droppedOverlong = 0

    public init() {}

    public mutating func feed(_ bytes: some Sequence<UInt8>) -> [String] {
        var out: [String] = []
        for b in bytes {
            switch b {
            case 0x0D, 0x0A:
                emit(into: &out)
            case 0x24, 0x21: // $ !
                // 若当前缓冲是闭合的前导 Tag Block（\...\），不切行，保留完整语句给 NMEA.parse
                let isClosedTagBlock = current.count >= 2 && current.first == 0x5C && current.last == 0x5C && !current.contains(0x24) && !current.contains(0x21)
                if !isClosedTagBlock { emit(into: &out) }
                current.append(b)
            default:
                current.append(b)
                if current.count > Self.maxLineLength {
                    current.removeAll(keepingCapacity: true)
                    droppedOverlong += 1
                }
            }
        }
        return out
    }

    /// 连接断开等场景下取出残留的未结束行。
    public mutating func flush() -> String? {
        var out: [String] = []
        emit(into: &out)
        return out.first
    }

    private mutating func emit(into out: inout [String]) {
        guard !current.isEmpty else { return }
        out.append(String(decoding: current, as: UTF8.self))
        current.removeAll(keepingCapacity: true)
    }
}
