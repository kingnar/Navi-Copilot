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

    // MARK: 取数路线
    // 官方站在国内网络下常出现空白 / 超时 / 半截响应（weather-briefing 的 tide_service.py 实测记录），所以：
    // ① 先走自家新加坡中转（带重试与完整性校验、24 h / 12 h 缓存，境内到它很快）；
    // ② 中转不可达再官方直连（3 次重试 + 完整性校验）；③ 最后才用本地缓存。
    // 中转地址可在「官方 485 站」的「取数线路」里改 / 关；这是用户自己的服务器，只收到港口代码与日期。

    static let defaultRelay = "https://relay.example.com:8443"
    private var relayBase: URL? {
        let raw = (UserDefaults.standard.object(forKey: "tideRelayURL") as? String) ?? Self.defaultRelay
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !t.isEmpty, let u = URL(string: t), u.scheme == "https", u.host != nil else { return nil }
        return u
    }

    private func fetch(_ r: URLRequest, attempts: Int, accept: (Data, Int) throws -> Void) async throws -> Data {
        var last: Error = URLError(.unknown)
        for i in 0..<attempts {
            do {
                let (d, resp) = try await URLSession.shared.data(for: r)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                try accept(d, code)
                return d
            } catch let e as OfficialTideError where e == .limited7Days || e == .limited30Days || e == .noData || e == .relayUnavailableData {
                throw e   // 业务性结论，重试没用
            } catch { last = error }
            if i + 1 < attempts { try? await Task.sleep(nanoseconds: UInt64(0.8 * Double(i + 1) * 1_000_000_000)) }
        }
        throw last
    }

    /// 返回 (港口, 是否来自过期缓存, 线路)。
    func ports(force: Bool = false) async throws -> (ports: [OfficialPort], stale: Bool, route: String) {
        if !force, let a = age(portsFile), a < portsFresh, let d = try? Data(contentsOf: portsFile),
           let p = try? JSONDecoder().decode([OfficialPort].self, from: d), !p.isEmpty { return (p, false, "缓存") }
        var failures: [String] = []
        func save(_ p: [OfficialPort]) { try? JSONEncoder().encode(p).write(to: portsFile, options: .atomic) }
        if let rb = relayBase {
            do {
                var r = URLRequest(url: rb.appending(path: "api/v1/tide/ports"))
                r.timeoutInterval = 15; r.cachePolicy = .reloadIgnoringLocalCacheData
                r.setValue(NaviUserAgent.value, forHTTPHeaderField: "User-Agent")
                var parsed: [OfficialPort] = []
                _ = try await fetch(r, attempts: 2) { d, code in
                    guard code == 200 else { throw OfficialTideError.serverCode(code) }
                    parsed = try OfficialTideParser.parseRelayPorts(d)
                }
                save(parsed); return (parsed, false, "新加坡中转")
            } catch { failures.append("中转：\(error.localizedDescription)") }
        }
        do {
            var r = URLRequest(url: URL(string: "\(base)/Tide/PortList?SiteGroup=3&TideType=0")!)
            r.timeoutInterval = 20; r.cachePolicy = .reloadIgnoringLocalCacheData
            r.setValue(NaviUserAgent.value, forHTTPHeaderField: "User-Agent")
            var parsed: [OfficialPort] = []
            _ = try await fetch(r, attempts: 3) { d, code in
                guard (200..<300).contains(code), let html = String(data: d, encoding: .utf8) else { throw OfficialTideError.serverCode(code) }
                guard html.range(of: "</html>", options: .caseInsensitive) != nil else { throw OfficialTideError.incompletePortList(0) }   // 半截响应
                parsed = try OfficialTideParser.parsePorts(html: html)
            }
            save(parsed); return (parsed, false, "官方直连")
        } catch { failures.append("官方直连：\(error.localizedDescription)") }
        if let d = try? Data(contentsOf: portsFile), let p = try? JSONDecoder().decode([OfficialPort].self, from: d), !p.isEmpty { return (p, true, "缓存") }
        throw RouteFailure(details: failures)
    }

    /// 返回 (当日数据, 是否来自过期缓存, 线路)。官方限制类结论原样抛出。
    func day(code: String, isoDate: String, force: Bool = false) async throws -> (data: OfficialDayData, stale: Bool, route: String) {
        let c = code.uppercased()
        guard OfficialTideParser.validPortCode(c), isoDate.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { throw OfficialTideError.badPortCode }
        let f = dayFile(c, isoDate)
        func cached(_ allowStale: Bool) -> OfficialDayData? {
            guard let a = age(f), a <= dayKeep, allowStale || a <= dayFresh, let d = try? Data(contentsOf: f) else { return nil }
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            return try? dec.decode(OfficialDayData.self, from: d)
        }
        if !force, let hit = cached(false) { return (hit, false, "缓存") }
        func store(_ d: OfficialDayData) -> OfficialDayData {
            var day = d; day.fetchedAt = Date()
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            try? enc.encode(day).write(to: f, options: .atomic)
            return day
        }
        var failures: [String] = []
        if let rb = relayBase {
            do {
                var comps = URLComponents(url: rb.appending(path: "api/v1/tide/data"), resolvingAgainstBaseURL: false)!
                comps.queryItems = [URLQueryItem(name: "port", value: c), URLQueryItem(name: "date", value: isoDate)]
                var r = URLRequest(url: comps.url!)
                r.timeoutInterval = 25; r.cachePolicy = .reloadIgnoringLocalCacheData
                r.setValue(NaviUserAgent.value, forHTTPHeaderField: "User-Agent")
                var parsed: OfficialDayData?
                _ = try await fetch(r, attempts: 2) { d, code in
                    if code == 400 { throw OfficialTideError.limited30Days }   // 超出中转可查范围（今天起 14 天）
                    guard code == 200 else { throw OfficialTideError.serverCode(code) }
                    parsed = try OfficialTideParser.parseRelayDay(d, portCode: c, isoDate: isoDate)
                }
                if let parsed { return (store(parsed), false, "新加坡中转") }
            } catch let e as OfficialTideError where e == .limited30Days || e == .relayUnavailableData {
                throw e   // 中转已明确「官方没有这天」，再直连只会同样失败或拿到受限结果
            } catch { failures.append("中转：\(error.localizedDescription)") }
        }
        do {
            var r = URLRequest(url: URL(string: "\(base)/Tide/GetTideData")!)
            r.httpMethod = "POST"; r.timeoutInterval = 20; r.cachePolicy = .reloadIgnoringLocalCacheData
            r.setValue(NaviUserAgent.value, forHTTPHeaderField: "User-Agent")
            r.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
            r.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            r.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            r.setValue("\(base)/Tide/TideData?PortCode=\(c)&TideType=0&SiteGroup=3&DataType=1", forHTTPHeaderField: "Referer")
            r.setValue(base, forHTTPHeaderField: "Origin")
            r.httpBody = try JSONSerialization.data(withJSONObject: ["PortCode": c, "TideType": "0", "Date": isoDate])
            var parsed: OfficialDayData?
            _ = try await fetch(r, attempts: 3) { d, code in
                guard (200..<300).contains(code) else { throw OfficialTideError.serverCode(code) }
                parsed = try OfficialTideParser.parseDay(d, portCode: c, isoDate: isoDate)   // 半截 / 空白响应会在这里解析失败 → 重试
            }
            if let parsed { return (store(parsed), false, "官方直连") }
        } catch let e as OfficialTideError where e == .limited7Days || e == .limited30Days || e == .noData {
            throw e
        } catch { failures.append("官方直连：\(error.localizedDescription)") }
        if let old = cached(true) { return (old, true, "缓存") }
        throw RouteFailure(details: failures)
    }
}

/// 所有线路都失败时的汇总错误，便于界面告诉用户到底是哪条线路卡住。
struct RouteFailure: LocalizedError {
    let details: [String]
    var errorDescription: String? { details.isEmpty ? "无法取得官方潮汐数据" : details.joined(separator: "；") }
}
