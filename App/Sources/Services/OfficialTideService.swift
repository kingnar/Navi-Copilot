import Foundation
import NaviCore

/// 国家海洋信息中心潮汐平台（publictide.nmdis.org.cn）的在线查询：港口清单 24 h 缓存，逐日数据 12 h 新鲜 / 14 天离线保留。
/// 请求带本 App 自己的 User-Agent；POST 头与该网页自己的前端请求一致（Referer / Origin / X-Requested-With）。
final class OfficialTideService: @unchecked Sendable {
    static let shared = OfficialTideService()
    private let base = OfficialTideParser.baseURL
    private let portsFresh: TimeInterval = 24 * 3600, dayFresh: TimeInterval = 12 * 3600, dayKeep: TimeInterval = 14 * 86400

    private var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "OfficialTide", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private var portsFile: URL { dir.appending(path: "ports.json") }
    private func dayFile(_ c: String, _ d: String) -> URL { dir.appending(path: "day_\(c)_\(d).json") }

    private func age(_ u: URL) -> TimeInterval? {
        guard let m = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date else { return nil }
        return Date().timeIntervalSince(m)
    }

    func purgeOld() {
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("day_") {
            if let a = age(f), a > dayKeep { try? FileManager.default.removeItem(at: f) }
        }
    }

    /// 返回 (港口, 是否来自过期缓存)。联网失败时退回本地缓存。
    func ports(force: Bool = false) async throws -> (ports: [OfficialPort], stale: Bool) {
        if !force, let a = age(portsFile), a < portsFresh, let d = try? Data(contentsOf: portsFile),
           let p = try? JSONDecoder().decode([OfficialPort].self, from: d), !p.isEmpty { return (p, false) }
        do {
            var r = URLRequest(url: URL(string: "\(base)/Tide/PortList?SiteGroup=3&TideType=0")!)
            r.timeoutInterval = 22; r.cachePolicy = .reloadIgnoringLocalCacheData
            r.setValue(NaviUserAgent.value, forHTTPHeaderField: "User-Agent")
            let (d, resp) = try await URLSession.shared.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code), let html = String(data: d, encoding: .utf8) else { throw OfficialTideError.serverCode(code) }
            let p = try OfficialTideParser.parsePorts(html: html)
            try? JSONEncoder().encode(p).write(to: portsFile, options: .atomic)
            return (p, false)
        } catch {
            if let d = try? Data(contentsOf: portsFile), let p = try? JSONDecoder().decode([OfficialPort].self, from: d), !p.isEmpty { return (p, true) }
            throw error
        }
    }

    /// 返回 (当日数据, 是否来自过期缓存)。联网失败退回本地缓存（14 天内）；官方限制类错误不退缓存之外的任何东西，原样抛出。
    func day(code: String, isoDate: String, force: Bool = false) async throws -> (data: OfficialDayData, stale: Bool) {
        let c = code.uppercased()
        guard OfficialTideParser.validPortCode(c), isoDate.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { throw OfficialTideError.badPortCode }
        let f = dayFile(c, isoDate)
        func cached(_ allowStale: Bool) -> OfficialDayData? {
            guard let a = age(f), a <= dayKeep, allowStale || a <= dayFresh, let d = try? Data(contentsOf: f) else { return nil }
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            return try? dec.decode(OfficialDayData.self, from: d)
        }
        if !force, let hit = cached(false) { return (hit, false) }
        var r = URLRequest(url: URL(string: "\(base)/Tide/GetTideData")!)
        r.httpMethod = "POST"; r.timeoutInterval = 22; r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue(NaviUserAgent.value, forHTTPHeaderField: "User-Agent")
        r.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        r.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        r.setValue("\(base)/Tide/TideData?PortCode=\(c)&TideType=0&SiteGroup=3&DataType=1", forHTTPHeaderField: "Referer")
        r.setValue(base, forHTTPHeaderField: "Origin")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["PortCode": c, "TideType": "0", "Date": isoDate])
        do {
            let (d, resp) = try await URLSession.shared.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else { throw OfficialTideError.serverCode(code) }
            var day = try OfficialTideParser.parseDay(d, portCode: c, isoDate: isoDate)
            day.fetchedAt = Date()
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            try? enc.encode(day).write(to: f, options: .atomic)
            return (day, false)
        } catch let e as OfficialTideError where e == .limited7Days || e == .limited30Days || e == .noData {
            throw e
        } catch {
            if let old = cached(true) { return (old, true) }
            throw error
        }
    }
}
