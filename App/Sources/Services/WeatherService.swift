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
    var hourOffset = 0 { didSet { if oldValue != hourOffset { refreshSoon() } } }

    private(set) var points: [WxPoint] = []
    private(set) var revision = 0
    private(set) var forecastUpdated: Date?
    private(set) var marineUpdated: Date?
    private(set) var forecastError: String?
    private(set) var marineError: String?
    private(set) var busy = false

    private(set) var routeRows: [RouteWxRow] = []
    private(set) var routeBusy = false
    private(set) var routeNote: String?

    @ObservationIgnored private var bounds: (s: Double, w: Double, n: Double, e: Double)?
    @ObservationIgnored private var task: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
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
        bounds = (south, west, north, east)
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
    private func fetch(base: String, lats: [Double], lons: [Double], vars: [String]) async throws -> [[String: [Any]]] {
        func j(_ a: [Double]) -> String { a.map { String(format: "%.3f", $0) }.joined(separator: ",") }
        var u = URLComponents(string: base)!
        u.queryItems = [.init(name: "latitude", value: j(lats)), .init(name: "longitude", value: j(lons)),
                        .init(name: "hourly", value: vars.joined(separator: ",")), .init(name: "timeformat", value: "unixtime"),
                        .init(name: "forecast_days", value: "5"), .init(name: "wind_speed_unit", value: "kn")]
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
                let hs = try await fetch(base: "https://api.open-meteo.com/v1/forecast", lats: lats, lons: lons, vars: ["wind_speed_10m", "wind_direction_10m", "pressure_msl"])
                for (i, h) in hs.enumerated() where i < pts.count {
                    guard let t = h["time"], let k = Self.idx(t, at: dates[i]) else { continue }
                    pts[i].windKn = Self.val(h, "wind_speed_10m", k); pts[i].windFrom = Self.val(h, "wind_direction_10m", k)
                    pts[i].pressure = Self.val(h, "pressure_msl", k)
                }
            } catch { fErr = "获取失败：\(error.localizedDescription)" }
        }
        if marine {
            do {
                let hs = try await fetch(base: "https://marine-api.open-meteo.com/v1/marine", lats: lats, lons: lons, vars: ["wave_height", "wave_direction", "ocean_current_velocity", "ocean_current_direction"])
                for (i, h) in hs.enumerated() where i < pts.count {
                    guard let t = h["time"], let k = Self.idx(t, at: dates[i]) else { continue }
                    pts[i].waveM = Self.val(h, "wave_height", k); pts[i].waveFrom = Self.val(h, "wave_direction", k)
                    pts[i].curKn = Self.val(h, "ocean_current_velocity", k).map { $0 / 1.852 }; pts[i].curTo = Self.val(h, "ocean_current_direction", k)
                }
            } catch { mErr = "获取失败：\(error.localizedDescription)" }
        }
        return (pts, fErr, mErr)
    }

    func refresh() async {
        guard show, let b = bounds, needsForecast || needsMarine else { points = []; revision += 1; return }
        busy = true; defer { busy = false }
        let cols = 4, rows = 5
        var lats: [Double] = [], lons: [Double] = []
        let dLat = b.n - b.s, dLon = b.e - b.w
        guard dLat > 0, dLon > 0, dLat < 40, dLon < 60 else { points = []; forecastError = "视野过大，请放大地图"; revision += 1; return }
        for r in 0..<rows { for c in 0..<cols {
            lats.append(b.s + dLat * (0.08 + 0.84 * Double(r) / Double(rows - 1)))
            lons.append(b.w + dLon * (0.08 + 0.84 * Double(c) / Double(cols - 1)))
        } }
        let when = Date().addingTimeInterval(Double(hourOffset) * 3600)
        let r = await sample(lats: lats, lons: lons, at: Array(repeating: when, count: lats.count), forecast: needsForecast, marine: needsMarine)
        guard !Task.isCancelled else { return }
        points = r.pts; revision += 1
        if needsForecast { forecastError = r.fErr; if r.fErr == nil { forecastUpdated = .now } }
        if needsMarine { marineError = r.mErr; if r.mErr == nil { marineUpdated = .now } }
    }

    // MARK: 沿线天气与 ETA

    /// 沿航线取至多 8 点，按 `knots` 推算各点到达时刻，取该时刻的预报。
    func loadRoute(_ r: Route, knots: Double) async {
        routeBusy = true; routeNote = nil; defer { routeBusy = false }
        guard knots >= 0.5 else { routeNote = "航速过低，无法推算 ETA"; return }
        let s = r.samples(maxCount: 8)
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
