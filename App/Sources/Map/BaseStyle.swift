import Foundation

/// 底图样式：本地离线（默认，船上可用）或在线矢量样式（OpenFreeMap、Open Waters、MapTiler；需联网，岸上用）。
enum BaseStyle: String, CaseIterable, Identifiable {
    case offline, liberty, bright, positron, openWaters, mapTiler
    var id: String { rawValue }

    var title: String {
        switch self {
        case .offline: "离线（Natural Earth）"
        case .liberty: "OpenFreeMap Liberty"
        case .bright: "OpenFreeMap Bright"
        case .positron: "OpenFreeMap Positron"
        case .openWaters: "Open Waters（Seamap 陆地 + 海标 / Seascape 水深）"
        case .mapTiler: "MapTiler（需自备密钥）"
        }
    }

    /// 来源明示「不得用于航行」的样式：设置页须同时提示。
    var notForNavigation: Bool { self == .openWaters }

    static var offlineURL: URL? { Bundle.main.url(forResource: "style", withExtension: "json", subdirectory: "style") }
}

/// MapTiler 可选地图（样式 ID 取自 MapTiler 官方 client-js 的样式清单，v4 为当前版本；未用真实密钥实测）。
enum MapTilerMap: String, CaseIterable, Identifiable {
    case streets, ocean, satellite, hybrid, topo, basic, vector, custom
    var id: String { rawValue }

    var title: String {
        switch self {
        case .streets: "Streets（街道）"
        case .ocean: "Ocean（海底地形晕渲）"
        case .satellite: "Satellite（卫星）"
        case .hybrid: "Satellite with labels（卫星 + 注记）"
        case .topo: "Topo（地形）"
        case .basic: "Basic（基础）"
        case .vector: "Vector（OpenMapTiles 矢量瓦片，省配额）"
        case .custom: "Custom map（自定义地图 ID / 样式地址）"
        }
    }

    /// 官方样式 ID；vector / custom 另行处理。
    var styleID: String? {
        switch self {
        case .streets: "streets-v4"
        case .ocean: "ocean-v4"
        case .satellite: "satellite-v4"
        case .hybrid: "hybrid-v4"
        case .topo: "topo-v4"
        case .basic: "base-v4"
        case .vector, .custom: nil
        }
    }
}

/// 由设置推出的、地图实际要加载的样式。
struct StyleSelection: Equatable {
    var base: BaseStyle = .offline
    var url: URL?
    var attribution: String?
    /// Open Waters 的 Seamap 样式里内含 Seascape 水深图层；只选 Seamap 时隐藏它们。
    var hideSeascapeLayers = false
    /// MapTiler「Vector」：用 OpenFreeMap Liberty 的图层样式 + MapTiler 的 OpenMapTiles 矢量瓦片，需要 key 现场生成样式。
    var mapTilerVector = false
    var key: String?

    /// 变了就必须重载样式（只改 Seascape 显隐不用）。
    var loadID: String { "\(base.rawValue)|\(url?.absoluteString ?? "")|\(mapTilerVector)|\(key ?? "")" }

    static let seascapeLayerIDs = ["depth-shading", "depth-areas", "unsurveyed", "contour-lines", "contour-labels", "soundings"]
}

enum MapTilerKey {
    static let account = "maptiler"
    static var saved: String? { let k = Keychain.get(account); return (k?.isEmpty ?? true) ? nil : k }

    /// 自定义地图：纯 ID，或 MapTiler 域名下的 https 样式地址（密钥只发给 MapTiler 自己的域名）。
    static func styleURL(path: String, key: String) -> URL? {
        var c = URLComponents()
        c.scheme = "https"; c.host = "api.maptiler.com"; c.path = path
        c.queryItems = [URLQueryItem(name: "key", value: key)]
        return c.url
    }

    static func customURL(_ raw: String, key: String) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("https://") {
            guard let u = URL(string: t), let h = u.host?.lowercased(), h == "api.maptiler.com" || h == "api.maptiler.eu" else { return nil }
            var c = URLComponents(url: u, resolvingAgainstBaseURL: false)
            c?.queryItems = [URLQueryItem(name: "key", value: key)]
            return c?.url
        }
        guard !t.isEmpty, t.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return styleURL(path: "/maps/\(t)/style.json", key: key)
    }
}

/// 「Vector」所需的样式：取 OpenFreeMap Liberty 的图层定义，把矢量数据源换成 MapTiler 的 v3 瓦片。
/// 密钥会短暂写进 Caches 里的样式文件，样式加载完成（或失败）后立即删除。
enum MapTilerVectorStyle {
    static var fileURL: URL { FileManager.default.temporaryDirectory.appending(path: "navi-mt-vector-style.json") }
    static func cleanup() { try? FileManager.default.removeItem(at: fileURL) }

    static func build(key: String) async throws -> URL {
        var r = URLRequest(url: URL(string: "https://tiles.openfreemap.org/styles/liberty")!)
        r.setValue(NaviUserAgent.value, forHTTPHeaderField: "User-Agent"); r.timeoutInterval = 20
        let (d, resp) = try await URLSession.shared.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              var j = try JSONSerialization.jsonObject(with: d) as? [String: Any],
              var src = j["sources"] as? [String: Any], var om = src["openmaptiles"] as? [String: Any] else { throw URLError(.cannotParseResponse) }
        om["url"] = "https://api.maptiler.com/tiles/v3/tiles.json?key=\(key)"
        src["openmaptiles"] = om; j["sources"] = src
        try JSONSerialization.data(withJSONObject: j).write(to: fileURL, options: .atomic)
        return fileURL
    }
}
