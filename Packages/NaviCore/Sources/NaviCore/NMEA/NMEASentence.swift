import Foundation

public enum NMEAParseError: Error, Equatable, Sendable {
    case empty
    case badStart
    case missingChecksum
    case checksumMismatch(expected: UInt8, actual: UInt8)
    case malformed
}

/// 一条通过校验的 NMEA 0183 语句（尚未解释字段含义）。
public struct NMEASentence: Equatable, Sendable {
    /// 起始符：`$` 普通语句，`!` 封装语句（AIS）。
    public let start: Character
    /// 通话器：标准语句两个字母（GP、HE、AI…）；专有语句为 "P"。
    public let talker: String
    /// 语句类型：标准语句三个字母（GGA…）；专有语句为 `P` 之后的整段标识（如 KSNTEK）。
    public let type: String
    public let fields: [String]
    public let raw: String

    public var isProprietary: Bool { talker == "P" }
}

public enum NMEA {
    /// 校验并拆分一行。允许前导 tag block（`\...\`），允许尾部空白。
    public static func parse(_ line: String) -> Result<NMEASentence, NMEAParseError> {
        var s = Substring(line.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !s.isEmpty else { return .failure(.empty) }
        if s.first == "\\", let end = s.dropFirst().firstIndex(of: "\\") {
            s = s[s.index(after: end)...]
        }
        guard let first = s.first, first == "$" || first == "!" else { return .failure(.badStart) }
        guard let star = s.lastIndex(of: "*") else { return .failure(.missingChecksum) }
        let body = s[s.index(after: s.startIndex)..<star]
        let csText = s[s.index(after: star)...]
        guard csText.count == 2, let expected = UInt8(csText, radix: 16) else { return .failure(.malformed) }
        var actual: UInt8 = 0
        for u in body.utf8 { actual ^= u }
        guard actual == expected else { return .failure(.checksumMismatch(expected: expected, actual: actual)) }

        let parts = body.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard let head = parts.first, head.count >= 3 else { return .failure(.malformed) }
        let talker: String
        let type: String
        if head.hasPrefix("P") && head.count >= 4 {
            talker = "P"
            type = String(head.dropFirst())
        } else {
            guard head.count == 5 else { return .failure(.malformed) }
            talker = String(head.prefix(2))
            type = String(head.suffix(3))
        }
        return .success(NMEASentence(start: first, talker: talker, type: type,
                                     fields: Array(parts.dropFirst()), raw: String(s)))
    }

    /// 生成带校验和的语句（供发生器与测试使用）。`body` 不含起始符与 `*`。
    public static func sentence(start: Character = "$", body: String) -> String {
        var cs: UInt8 = 0
        for u in body.utf8 { cs ^= u }
        return "\(start)\(body)*\(String(format: "%02X", cs))"
    }
}
