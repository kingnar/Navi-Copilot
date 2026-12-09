import Foundation

/// 国家海洋信息中心「潮汐潮流信息服务平台」（publictide.nmdis.org.cn）的港口清单与逐日潮汐的解析。
/// 数据来自该平台网页自己使用的接口，非公开 API；格式随时可能变，解析失败要明确报错而不是猜。
public struct OfficialPort: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String { code }
    public let code: String
    public let name: String
    public init(code: String, name: String) { self.code = code; self.name = name }
}

public struct OfficialExtreme: Codable, Sendable, Equatable {
    /// 测站当地时间 "HH:mm"
    public let time: String
    public let heightCm: Double
    public let isHigh: Bool
    public var hour: Double? {
        let p = time.split(separator: ":")
        guard p.count == 2, let h = Double(p[0]), let m = Double(p[1]) else { return nil }
        return h + m / 60
    }
}

public struct OfficialDayData: Codable, Sendable, Equatable {
    public let portCode: String
    public let portName: String
    public let date: String           // yyyy-MM-dd
    public let coordinate: String?
    public let benchmark: String?
    public let timezoneOffsetMin: Int?
    /// 0–23 时逐时潮高（cm，相对 benchmark）；缺测为 nil。
    public let hourlyCm: [Double?]
    public let extremes: [OfficialExtreme]
    public var fetchedAt: Date?
}

public enum OfficialTideError: Error, Equatable, LocalizedError {
    case incompletePortList(Int), formatUnknown, limited7Days, limited30Days, serverCode(Int), noData, hourlyIncomplete, badPortCode, relayUnavailableData, relayUnauthorized
    public var errorDescription: String? {
        switch self {
        case .incompletePortList(let n): "官方港口清单响应不完整（只解析到 \(n) 个站点）"
        case .formatUnknown: "官方潮汐接口返回格式无法识别"
        case .limited7Days: "官方限制：未登录用户只能查看最近 7 天数据"
        case .limited30Days: "官方限制：只能查看最近 30 天数据"
        case .serverCode(let c): "官方潮汐接口返回错误代码 \(c)"
        case .noData: "官方暂无该港口当日潮汐数据"
        case .hourlyIncomplete: "官方逐时潮汐数据不完整"
        case .badPortCode: "站点代码格式无效"
        case .relayUnavailableData: "中转服务只有离线推算、没有该日官方数据"
        case .relayUnauthorized: "中转服务拒绝访问：访问口令未填或不对（见「取数线路」）"
        }
    }
}

public enum OfficialTideParser {
    public static let baseURL = "https://publictide.nmdis.org.cn"

    public static func validPortCode(_ c: String) -> Bool { c.range(of: "^[A-Z]{1,3}[0-9]{2,5}$", options: .regularExpression) != nil }

    public static func parsePorts(html: String) throws -> [OfficialPort] {
        let anchor = try NSRegularExpression(pattern: #"<a\b[^>]*\bclass\s*=\s*["'][^"']*\ba_portlist\b[^"']*["'][^>]*>(.*?)</a>"#,
                                             options: [.caseInsensitive, .dotMatchesLineSeparators])
        let code = try NSRegularExpression(pattern: #"\bportcode\s*=\s*["']([^"']*)["']"#, options: [.caseInsensitive])
        let ns = html as NSString
        var out: [OfficialPort] = [], seen = Set<String>()
        for m in anchor.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let whole = ns.substring(with: m.range)
            guard let cm = code.firstMatch(in: whole, range: NSRange(location: 0, length: (whole as NSString).length)) else { continue }
            let c = (whole as NSString).substring(with: cm.range(at: 1)).trimmingCharacters(in: .whitespaces).uppercased()
            let label = ns.substring(with: m.range(at: 1))
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard validPortCode(c), !label.isEmpty, seen.insert(c).inserted else { continue }
            out.append(OfficialPort(code: c, name: label))
        }
        guard out.count > 100 else { throw OfficialTideError.incompletePortList(out.count) }
        return out
    }

    /// TimeArea "-0800" 表示 UTC+8（符号与常规相反）。
    public static func timezoneOffsetMin(fromTimeArea raw: String) -> Int? {
        guard raw.count == 5, let sign = raw.first, sign == "+" || sign == "-",
              let hh = Int(raw.dropFirst().prefix(2)), let mm = Int(raw.suffix(2)) else { return nil }
        return (sign == "-" ? 1 : -1) * (hh * 60 + mm)
    }

    public static func parseDay(_ data: Data, portCode: String, isoDate: String) throws -> OfficialDayData {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw OfficialTideError.formatUnknown }
        let code = (raw["Code"] as? NSNumber)?.intValue ?? Int(String(describing: raw["Code"] ?? ""))
        if code == 201 { throw OfficialTideError.limited7Days }
        if code == 202 { throw OfficialTideError.limited30Days }
        if let code, code != 200 { throw OfficialTideError.serverCode(code) }
        guard let rawData = raw["Data"], !(rawData is NSNull) else { throw OfficialTideError.noData }
        let day: [String: Any]
        if let s = rawData as? String {
            if s.trimmingCharacters(in: .whitespacesAndNewlines) == "null" { throw OfficialTideError.noData }
            guard let d = s.data(using: .utf8), let p = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { throw OfficialTideError.formatUnknown }
            day = p
        } else if let p = rawData as? [String: Any] { day = p } else { throw OfficialTideError.formatUnknown }

        let report = day["report"] as? [String: Any] ?? [:]
        let values = day["data"] as? [String: Any] ?? [:]
        func num(_ v: Any?) -> Double? {
            if let n = v as? NSNumber { return n.doubleValue }
            if let s = v as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
            return nil
        }
        func str(_ v: Any?) -> String? {
            guard let v, !(v is NSNull) else { return nil }
            return String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let hourly: [Double?] = (0..<24).map { num(values["a\($0)"]) }
        guard hourly.compactMap({ $0 }).count >= 12 else { throw OfficialTideError.hourlyIncomplete }

        let rawEx: [(String, Double)] = (0..<8).compactMap { i in
            guard let t = str(values["cs\(i)"]), !t.isEmpty, let h = num(values["cg\(i)"]) else { return nil }
            return (t, h)
        }
        func interp(_ h: Double) -> Double? {
            let c = max(0, min(23, h)); let i = min(Int(c), 22)
            guard let a = hourly[i], let b = hourly[i + 1] else { return hourly[i] }
            return a + (b - a) * (c - Double(i))
        }
        var extremes: [OfficialExtreme] = []
        var prevHigh: Bool?
        for (i, e) in rawEx.enumerated() {
            let p = i > 0 ? rawEx[i - 1].1 : nil, n = i + 1 < rawEx.count ? rawEx[i + 1].1 : nil
            let parts = e.0.split(separator: ":")
            let hr = parts.count == 2 ? (Double(parts[0]) ?? 0) + (Double(parts[1]) ?? 0) / 60 : 0
            let isHigh: Bool
            if let p, let n, e.1 >= p, e.1 >= n, e.1 > p || e.1 > n { isHigh = true }
            else if let p, let n, e.1 <= p, e.1 <= n, e.1 < p || e.1 < n { isHigh = false }
            else {
                let refs = [interp(max(0, hr - 1.5)), interp(min(23, hr + 1.5))].compactMap { $0 }
                if refs.count == 2, let mx = refs.max(), let mn = refs.min(), mx > mn {
                    isHigh = e.1 >= mx ? true : (e.1 <= mn ? false : e.1 >= (refs[0] + refs[1]) / 2)
                } else if let p, abs(e.1 - p) >= 2 { isHigh = e.1 > p }
                else if let n, abs(e.1 - n) >= 2 { isHigh = e.1 > n }
                else if let prevHigh { isHigh = !prevHigh }
                else { let v = hourly.compactMap { $0 }; isHigh = e.1 >= v.reduce(0, +) / Double(v.count) }
            }
            prevHigh = isHigh
            extremes.append(OfficialExtreme(time: e.0, heightCm: e.1, isHigh: isHigh))
        }
        let area = str(report["TimeArea"]) ?? ""
        return OfficialDayData(portCode: portCode, portName: str(report["Title"]) ?? "", date: isoDate,
                               coordinate: str(report["Coordinate"])?.split(whereSeparator: \.isWhitespace).joined(separator: " "),
                               benchmark: str(report["Benchmark"]), timezoneOffsetMin: timezoneOffsetMin(fromTimeArea: area),
                               hourlyCm: hourly, extremes: extremes, fetchedAt: nil)
    }

    // MARK: 新加坡中转服务（weather-briefing 的 /api/v1/tide/*）

    /// 中转服务的港口清单：`{"ok":true,"ports":[{"code","name","datatype"}]}`。
    public static func parseRelayPorts(_ data: Data) throws -> [OfficialPort] {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let arr = j["ports"] as? [[String: Any]] else { throw OfficialTideError.formatUnknown }
        var out: [OfficialPort] = [], seen = Set<String>()
        for p in arr {
            guard let c = (p["code"] as? String)?.trimmingCharacters(in: .whitespaces).uppercased(), validPortCode(c),
                  let n = (p["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty, seen.insert(c).inserted else { continue }
            out.append(OfficialPort(code: c, name: n))
        }
        guard out.count > 100 else { throw OfficialTideError.incompletePortList(out.count) }
        return out
    }

    /// 中转服务的逐日数据。服务端在官方不可达或超出可查范围时会改用内置调和分潮推算（`offline_harmonic`），
    /// 那不是官方数据，必须当作「无官方数据」处理，不能混进「官方」曲线。
    public static func parseRelayDay(_ data: Data, portCode: String, isoDate: String) throws -> OfficialDayData {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw OfficialTideError.formatUnknown }
        if (j["offline_harmonic"] as? Bool) == true || ((j["evidence_tag"] as? String)?.contains("调和推算") ?? false) { throw OfficialTideError.relayUnavailableData }
        guard (j["ok"] as? Bool) == true, let hr = j["hourly_cm"] as? [Any], hr.count >= 24 else { throw OfficialTideError.formatUnknown }
        let hourly: [Double?] = (0..<24).map { (hr[$0] as? NSNumber)?.doubleValue }
        guard hourly.compactMap({ $0 }).count >= 12 else { throw OfficialTideError.hourlyIncomplete }
        let ex: [OfficialExtreme] = ((j["extremes"] as? [[String: Any]]) ?? []).compactMap {
            guard let t = $0["time"] as? String, let h = ($0["height_cm"] as? NSNumber)?.doubleValue, let ty = $0["type"] as? String else { return nil }
            return OfficialExtreme(time: t, heightCm: h, isHigh: ty == "high")
        }
        func str(_ k: String) -> String? { (j[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        return OfficialDayData(portCode: portCode, portName: str("port_name") ?? "", date: isoDate, coordinate: str("coordinate"),
                               benchmark: str("benchmark"), timezoneOffsetMin: (j["timezone_offset_min"] as? NSNumber)?.intValue,
                               hourlyCm: hourly, extremes: ex, fetchedAt: nil)
    }
}
