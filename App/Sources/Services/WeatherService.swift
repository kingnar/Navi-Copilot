import Foundation
import Observation
import NaviCore

/// 格点天气读数（风向 / 浪向为「来向」，海流向为「去向」；单位 kn、m、hPa）。
struct WxPoint: Equatable {
    var lat: Double, lon: Double
    var windKn: Double?, windFrom: Double?, pressure: Double?
    var waveM: Double?, waveFrom: Double?
    var curKn: Double?, curTo: Double?
}

struct RouteWxRow: Identifiable {
    var id: Int
    var lat: Double, lon: Double
    var eta: Date
    var wx: WxPoint
}

/// 风 / 气压的预报模式（Open-Meteo `models` 参数）。
enum ForecastModel: String, CaseIterable, Identifiable {
    case ecmwf = "ecmwf_ifs", aifs = "ecmwf_aifs025_single", gfs = "gfs_seamless", icon = "icon_seamless", cma = "cma_grapes_global"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ecmwf: "ECMWF IFS（默认）"; case .aifs: "ECMWF AIFS（AI 模式）"; case .gfs: "NCEP GFS"
        case .icon: "DWD ICON"; case .cma: "CMA GRAPES（中国）"
        }
    }
}

/// 天气：风 / 气压来自 Open-Meteo 预报，浪 / 海流来自 Open-Meteo Marine（均为模式预报，不可用于导航）。
/// 请求只含格点经纬度，不带任何个人信息；失败不影响海图。
@MainActor
@Observable
final class WeatherModel {
    var show: Bool { didSet { UserDefaults.standard.set(show, forKey: "wxShow"); revision += 1; refreshSoon() } }
    var wind: Bool { didSet { UserDefaults.standard.set(wind, forKey: "wxWind"); revision += 1; refreshSoon() } }
    var pressure: Bool { didSet { UserDefaults.standard.set(pressure, forKey: "wxPressure"); revision += 1; refreshSoon() } }
    var waves: Bool { didSet { UserDefaults.standard.set(waves, forKey: "wxWaves"); revision += 1; refreshSoon() } }
    var currents: Bool { didSet { UserDefaults.standard.set(currents, forKey: "wxCurrents"); revision += 1; refreshSoon() } }
    /// 预报时刻 = 现在 + N 小时（0…72，步长 3）。
    /// 风 / 气压用哪个预报模式；浪 / 海流不受影响。
    var model: ForecastModel { didSet { UserDefaults.standard.set(model.rawValue, forKey: "wxModel"); forecastUpdated = nil; refreshSoon() } }
    var hourOffset = 0 { didSet { if oldValue != hourOffset { refreshSoon() } } }

    private(set) var points: [WxPoint] = []
    private(set) var revision = 0
    private(set) var forecastUpdated: Date?
    private(set) var marineUpdated: Date?
    private(set) var forecastError: String?
    private(set) var marineError: String?
    /// 浪 / 海流实际来自哪里："Copernicus Marine" 或回退的 "Open-Meteo Marine"。
    private(set) var marineSource = "Copernicus Marine"
    /// 中转地址（与气象导航同一台新加坡服务器）。只发送格点经纬度与时刻；设为空则直接用 Open-Meteo Marine。
    var oceanRelay: String { didSet { UserDefaults.standard.set(oceanRelay, forKey: "oceanRelayURL"); marineUpdated = nil; refreshSoon() } }
    static let defaultRelay = "https://relay.example.com:8443/api/v1/ocean"
    private(set) var busy = false
    private(set) var marineFallbackNote: String?

    private(set) var routeRows: [RouteWxRow] = []
    private(set) var routeBusy = false
    private(set) var routeNote: String?

    @ObservationIgnored private var bounds: (s: Double, w: Double, n: Double, e: Double)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var generation = 0   // 代际：旧任务收尾不得清掉新任务的 busy / inflight（审 P07）
    @ObservationIgnored private var inflight: (s: Double, w: Double, n: Double, e: Double)?

    /// 视野中心移动 < 25% 跨度，且跨度变化在 ±25% 内，视为同一视野。
    private static func similar(_ a: (s: Double, w: Double, n: Double, e: Double), _ b: (s: Double, w: Double, n: Double, e: Double)) -> Bool {
        let h = a.n - a.s, w = a.e - a.w
        guard h > 0, w > 0, b.n > b.s, b.e > b.w else { return false }
        let r1 = (b.n - b.s) / h, r2 = (b.e - b.w) / w
        guard (0.8...1.25).contains(r1), (0.8...1.25).contains(r2) else { return false }
        let dy = abs((b.n + b.s) - (a.n + a.s)) / 2, dx = abs((b.e + b.w) - (a.e + a.w)) / 2
        return dy < 0.25 * h && dx < 0.25 * w
    }

    init() {
        let d = UserDefaults.standard
        model = ForecastModel(rawValue: d.string(forKey: "wxModel") ?? "") ?? .ecmwf
        oceanRelay = d.string(forKey: "oceanRelayURL") ?? Self.defaultRelay
        show = d.object(forKey: "wxShow") as? Bool ?? false
        wind = d.object(forKey: "wxWind") as? Bool ?? true
        pressure = d.object(forKey: "wxPressure") as? Bool ?? false
        waves = d.object(forKey: "wxWaves") as? Bool ?? false
        currents = d.object(forKey: "wxCurrents") as? Bool ?? false
    }

    var needsForecast: Bool { wind || pressure }
    var needsMarine: Bool { waves || currents }

    /// 地图视野变化：去抖后刷新。
    func viewChanged(south: Double, west: Double, north: Double, east: Double) {
        let nb = (s: south, w: west, n: north, e: east)
        defer { bounds = nb }
        // 正在取数且视野只是小幅移动：不要作废进行中的请求（否则海流中转要等 20 s 以上，一动就重来，永远出不来）。
        if busy, let f = inflight, Self.similar(f, nb) { return }
        refreshSoon()
    }

    func refreshSoon() {
        task?.cancel()
        guard show, bounds != nil else { return }
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    // MARK: 网络

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20; c.httpAdditionalHeaders = ["User-Agent": NaviUserAgent.value]
        return URLSession(configuration: c)
    }()

    /// 逐小时数据 → 每个位置一个字典（`time` 为 unix 秒数组）。
    private func fetch(base: String, lats: [Double], lons: [Double], vars: [String], models: String? = nil) async throws -> [[String: [Any]]] {
        func j(_ a: [Double]) -> String { a.map { String(format: "%.3f", $0) }.joined(separator: ",") }
        var u = URLComponents(string: base)!
        u.queryItems = [.init(name: "latitude", value: j(lats)), .init(name: "longitude", value: j(lons)),
                        .init(name: "hourly", value: vars.joined(separator: ",")), .init(name: "timeformat", value: "unixtime"),
                        .init(name: "forecast_days", value: "5"), .init(name: "wind_speed_unit", value: "kn")]
        if let models { u.queryItems?.append(.init(name: "models", value: models)) }
        let (data, resp) = try await Self.session.data(from: u.url!)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let obj = try JSONSerialization.jsonObject(with: data)
        let arr = (obj as? [[String: Any]]) ?? [obj as? [String: Any] ?? [:]]
        return arr.map { ($0["hourly"] as? [String: [Any]]) ?? [:] }
    }

    private static func idx(_ times: [Any], at date: Date) -> Int? {
        let target = Int(date.timeIntervalSince1970 / 3600) * 3600
        let ts = times.compactMap { ($0 as? NSNumber)?.intValue }
        return ts.firstIndex { $0 >= target }
    }
    private static func val(_ h: [String: [Any]], _ k: String, _ i: Int) -> Double? {
        guard let a = h[k], i < a.count else { return nil }
        return (a[i] as? NSNumber)?.doubleValue
    }

    /// 在一组位置上取 `date` 时刻的读数。
    private func sample(lats: [Double], lons: [Double], at dates: [Date], forecast: Bool, marine: Bool) async -> (pts: [WxPoint], fErr: String?, mErr: String?) {
        var pts = zip(lats, lons).map { WxPoint(lat: $0, lon: $1) }
        var fErr: String?, mErr: String?
        if forecast {
            do {
                let hs = try await fetch(base: "https://api.open-meteo.com/v1/forecast", lats: lats, lons: lons, vars: ["wind_speed_10m", "wind_direction_10m", "pressure_msl"], models: model.rawValue)
                for (i, h) in hs.enumerated() where i < pts.count {
                    guard let t = h["time"], let k = Self.idx(t, at: dates[i]) else { continue }
                    pts[i].windKn = Self.val(h, "wind_speed_10m", k); pts[i].windFrom = Self.val(h, "wind_direction_10m", k)
                    pts[i].pressure = Self.val(h, "pressure_msl", k)
                }
            } catch {
                if Self.isCancel(error) { return (pts, nil, nil) }
                fErr = "获取失败：\(error.localizedDescription)"
            }
        }
        var marineNote: String?
        if marine {
            var done = false
            if let base = URL(string: oceanRelay), base.scheme == "https" {
                do {
                    try await relay(base, &pts, dates)
                    done = true; marineSource = "Copernicus Marine"
                } catch {
                    if Self.isCancel(error) { return (pts, nil, nil) }   // 被新视野取消不是中转故障，不回退、不写状态
                    marineNote = "Copernicus 中转不可用（\(Self.short(error))），已回退 Open-Meteo Marine"
                }
            }
            if !done {
                do {
                    let hs = try await fetch(base: "https://marine-api.open-meteo.com/v1/marine", lats: lats, lons: lons, vars: ["wave_height", "wave_direction", "ocean_current_velocity", "ocean_current_direction"])
                    for (i, h) in hs.enumerated() where i < pts.count {
                        guard let t = h["time"], let k = Self.idx(t, at: dates[i]) else { continue }
                        pts[i].waveM = Self.val(h, "wave_height", k); pts[i].waveFrom = Self.val(h, "wave_direction", k)
                        pts[i].curKn = Self.val(h, "ocean_current_velocity", k)   /* wind_speed_unit=kn 已使海流为节，勿再换算（审 P05） */; pts[i].curTo = Self.val(h, "ocean_current_direction", k)
                    }
                    marineSource = "Open-Meteo Marine"
                } catch {
                    if Self.isCancel(error) { return (pts, nil, nil) }
                    mErr = "获取失败：\(error.localizedDescription)"
                }
            }
            if mErr == nil { marineFallbackNote = marineNote }
        }
        return (pts, fErr, mErr)
    }

    private static func isCancel(_ e: Error) -> Bool { e is CancellationError || (e as? URLError)?.code == .cancelled || Task.isCancelled }

    private static func short(_ e: Error) -> String {
        if let u = e as? URLError { return u.code == .badServerResponse ? "服务端错误" : "网络不通" }
        return (e as? RelayError)?.message ?? "解析失败"
    }

    struct RelayError: Error { var message: String }
    static let relayKeyAccount = "oceanRelayKey"

    /// Copernicus Marine 中转：GET points?lat=&lon=&t=（t 为 unix 秒），返回浪高 / 浪向 / 流速 / 流向。
    private func relay(_ base: URL, _ pts: inout [WxPoint], _ dates: [Date]) async throws {
        func j(_ a: [Double]) -> String { a.map { String(format: "%.3f", $0) }.joined(separator: ",") }
        var u = URLComponents(url: base.appendingPathComponent("points"), resolvingAgainstBaseURL: false)!
        u.queryItems = [.init(name: "lat", value: j(pts.map(\.lat))), .init(name: "lon", value: j(pts.map(\.lon))),
                        .init(name: "t", value: dates.map { String(Int($0.timeIntervalSince1970)) }.joined(separator: ","))]
        var req = URLRequest(url: u.url!, timeoutInterval: 60)
        req.setValue(NaviUserAgent.value, forHTTPHeaderField: "User-Agent")
        if let k = Keychain.get(Self.relayKeyAccount), !k.isEmpty { req.setValue(k, forHTTPHeaderField: "X-Relay-Key") }   // 中转访问口令，只存 Keychain
        let (data, resp) = try await Self.session.data(for: req)
        guard let h = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard h.statusCode == 200 else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String
            throw RelayError(message: msg ?? "HTTP \(h.statusCode)")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], let arr = obj["points"] as? [[String: Any]], arr.count == pts.count
        else { throw RelayError(message: "返回格式不对") }
        func d(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
        for (i, p) in arr.enumerated() {
            pts[i].waveM = d(p["waveM"]); pts[i].waveFrom = d(p["waveFrom"]); pts[i].curKn = d(p["curKn"]); pts[i].curTo = d(p["curTo"])
        }
    }

    func refresh() async {
        guard show, let b = bounds, needsForecast || needsMarine else { points = []; revision += 1; return }
        generation += 1; let myGen = generation
        busy = true; inflight = b
        defer { if generation == myGen { busy = false; inflight = nil } }
        let cols = 4, rows = 5
        var lats: [Double] = [], lons: [Double] = []
        let dLat = b.n - b.s, dLon0 = b.e - b.w
        var dLon = dLon0
        if dLon < 0 { dLon += 360 }   // 视野跨 180° 经线（审 P07）
        guard dLat > 0, dLon > 0, dLat < 40, dLon < 60 else { points = []; forecastError = "视野过大，请放大地图"; revision += 1; return }
        // 格点吸附到 0.05°：小幅平移后坐标不变，服务器缓存可命中。
        func snap(_ x: Double) -> Double { (x / 0.05).rounded() * 0.05 }
        for r in 0..<rows { for c in 0..<cols {
            lats.append(snap(b.s + dLat * (0.08 + 0.84 * Double(r) / Double(rows - 1))))
            var x = snap(b.w + dLon * (0.08 + 0.84 * Double(c) / Double(cols - 1)))
            if x > 180 { x -= 360 } else if x < -180 { x += 360 }
            lons.append(x)
        } }
        let when = Date().addingTimeInterval(Double(hourOffset) * 3600)
        let dates = Array(repeating: when, count: lats.count)
        let f = needsForecast, m = needsMarine
        var merged = zip(lats, lons).map { WxPoint(lat: $0, lon: $1) }
        // 同一格点上已有的读数先带过来：先到的风 / 气压不得把图上现成的浪 / 海流清成空（审 P07）
        if points.count == merged.count, zip(points, merged).allSatisfy({ abs($0.lat - $1.lat) < 1e-6 && abs($0.lon - $1.lon) < 1e-6 }) {
            for i in merged.indices { merged[i] = points[i] }   // 本次请求的那一组字段稍后由结果覆盖
        }
        // 风 / 气压与浪 / 海流并行取数，谁先到谁先上图（海流中转冷启动要 20 s 以上，不能拖住风和气压）。
        await withTaskGroup(of: (Bool, [WxPoint], String?).self) { g in
            if f { g.addTask { let r = await self.sample(lats: lats, lons: lons, at: dates, forecast: true, marine: false); return (true, r.pts, r.fErr) } }
            if m { g.addTask { let r = await self.sample(lats: lats, lons: lons, at: dates, forecast: false, marine: true); return (false, r.pts, r.mErr) } }
            for await (isForecast, pts, err) in g {
                guard !Task.isCancelled, pts.count == merged.count else { continue }
                for i in merged.indices {
                    if isForecast { merged[i].windKn = pts[i].windKn; merged[i].windFrom = pts[i].windFrom; merged[i].pressure = pts[i].pressure }
                    else { merged[i].waveM = pts[i].waveM; merged[i].waveFrom = pts[i].waveFrom; merged[i].curKn = pts[i].curKn; merged[i].curTo = pts[i].curTo }
                }
                points = merged; revision += 1
                if isForecast { forecastError = err; if err == nil { forecastUpdated = .now } }
                else { marineError = err; if err == nil { marineUpdated = .now } }
            }
        }
        // 静止视野也要定时重刷（30 分钟），否则长时间停泊后天气永远不更新（审 P07）
        if !Task.isCancelled {
            ticker?.cancel()
            ticker = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1800))
                guard !Task.isCancelled else { return }
                self?.refreshSoon()
            }
        }
    }

    // MARK: 沿线天气与 ETA

    /// 沿航线取至多 8 点，按 `knots` 推算各点到达时刻，取该时刻的预报。
    func loadRoute(_ r: Route, knots: Double) async {
        routeBusy = true; routeNote = nil; defer { routeBusy = false }
        guard knots >= 0.5 else { routeNote = "航速过低，无法推算 ETA"; return }
        let s = r.samples(maxCount: 8)
        guard !s.isEmpty else { routeNote = "航线没有航路点"; return }
        let now = Date()
        let etas = s.map { now.addingTimeInterval($0.along / (knots * Units.mpsPerKnot)) }
        guard etas.last!.timeIntervalSince(now) < 4.5 * 86400 else { routeNote = "航程超过 4.5 天，预报范围不足，仅显示可覆盖部分"; return await finishRoute(s, etas.map { min($0, now.addingTimeInterval(4.4 * 86400)) }) }
        await finishRoute(s, etas)
    }

    private func finishRoute(_ s: [(wp: Waypoint, along: Double)], _ etas: [Date]) async {
        let r = await sample(lats: s.map(\.wp.lat), lons: s.map(\.wp.lon), at: etas, forecast: true, marine: true)
        routeRows = s.enumerated().map { RouteWxRow(id: $0.offset, lat: $0.element.wp.lat, lon: $0.element.wp.lon, eta: etas[$0.offset], wx: r.pts[$0.offset]) }
        if let e = r.fErr ?? r.mErr { routeNote = e }
        else if routeNote == nil, r.pts.allSatisfy({ $0.waveM == nil }) { routeNote = "沿线无浪 / 海流数据（陆地或近岸格点无海洋模式值）" }
    }
}
