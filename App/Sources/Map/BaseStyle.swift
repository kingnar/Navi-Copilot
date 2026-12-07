import Foundation
import UIKit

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

/// Open Waters Seamap 的样式把 `sprite` 写成两张图集的数组（base + freenauticalchart），MapLibre Native 7.1.0 只取第一张，
/// 浮标 / 灯桩 / 顶标等航标图标全在第二张里，于是只剩文字、看不到航标。
/// 这里改成单一图集（freenauticalchart）并去掉图标名前缀；base 图集只含陆上 POI（商店、餐馆等），航海用不到。
/// 样式不含密钥，缓存在 Caches，联网失败时用上次的缓存。
enum OpenWatersStyle {
    static let spriteURL = "https://tiles.openwaters.io/seamap/sprites/freenauticalchart"
    static var cacheURL: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "navi-ow-seamap-style.json") }

    static func isSeamap(_ u: URL?) -> Bool { u?.absoluteString.contains("/seamap/") == true }

    /// 把官方样式 JSON 改成 MapLibre Native 7.1.0 能解析的版本：
    /// 1. `sprite` 数组 → 单一图集（见上）。
    /// 2. 24 个航标图层（灯、浮标、灯桩、顶标、岩石、沉船等）的过滤器里用了 `["zoom"]`（按级别抽稀 cell_rank），
    ///    Native 的过滤器不支持 zoom，整层被丢弃——这才是「看不到航标」的主因。
    ///    处理：按过滤器里出现的级别阈值把图层拆成若干「级别段」副本，每段把 zoom 代成常数、设 minzoom / maxzoom。
    static func patch(_ data: Data) throws -> Data {
        guard var j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw URLError(.cannotParseResponse) }
        j["sprite"] = spriteURL
        if let layers = j["layers"] as? [[String: Any]] { j["layers"] = layers.map(legacyOverlap).flatMap(splitZoomFilter) }
        let out = try JSONSerialization.data(withJSONObject: j)
        guard var text = String(data: out, encoding: .utf8) else { throw URLError(.cannotParseResponse) }
        text = text.replacingOccurrences(of: "\"freenauticalchart:", with: "\"")
        return Data(text.utf8)
    }

    /// 新版样式规范的 `icon-overlap` / `text-overlap`（always / never / cooperate）→ 旧版布尔 `*-allow-overlap`。
    private static func legacyOverlap(_ layer: [String: Any]) -> [String: Any] {
        guard var lay = layer["layout"] as? [String: Any] else { return layer }
        for k in ["icon", "text"] {
            if let v = lay.removeValue(forKey: "\(k)-overlap") as? String {
                if v == "always" { lay["\(k)-allow-overlap"] = true } else if v == "never" { lay["\(k)-allow-overlap"] = false }
            }
        }
        var l = layer; l["layout"] = lay
        return l
    }

    private static func isZoom(_ x: Any) -> Bool {
        guard let a = x as? [Any], a.count == 1, (a[0] as? String) == "zoom" else { return false }
        return true
    }

    private static func hasZoom(_ x: Any) -> Bool {
        if isZoom(x) { return true }
        if let a = x as? [Any] { return a.contains { hasZoom($0) } }
        return false
    }

    /// 收集过滤器里的级别阈值：step 的断点、与 zoom 比较的常数。
    private static func thresholds(_ x: Any, into set: inout Set<Double>) {
        guard let a = x as? [Any] else { return }
        if (a.first as? String) == "step", a.count >= 3, isZoom(a[1]) {
            var i = 3
            while i < a.count { if let t = (a[i] as? NSNumber)?.doubleValue { set.insert(t) }; i += 2 }
        } else if a.count == 3, let op = a[0] as? String, ["<", "<=", ">", ">=", "==", "!="].contains(op) {
            if isZoom(a[1]), let t = (a[2] as? NSNumber)?.doubleValue { set.insert(t) }
            if isZoom(a[2]), let t = (a[1] as? NSNumber)?.doubleValue { set.insert(t) }
        }
        a.forEach { thresholds($0, into: &set) }
    }

    /// 把表达式里的 zoom 代成常数 z。
    private static func resolve(_ x: Any, zoom z: Double) -> Any {
        guard let a = x as? [Any] else { return x }
        if (a.first as? String) == "step", a.count >= 3, isZoom(a[1]) {
            var v = a[2]
            var i = 3
            while i + 1 < a.count { if let t = (a[i] as? NSNumber)?.doubleValue, z >= t { v = a[i + 1] }; i += 2 }
            return resolve(v, zoom: z)
        }
        if a.count == 3, let op = a[0] as? String, ["<", "<=", ">", ">=", "==", "!="].contains(op) {
            let l = isZoom(a[1]) ? z : (a[1] as? NSNumber)?.doubleValue
            let r = isZoom(a[2]) ? z : (a[2] as? NSNumber)?.doubleValue
            if (isZoom(a[1]) || isZoom(a[2])), let l, let r {
                switch op {
                case "<": return l < r
                case "<=": return l <= r
                case ">": return l > r
                case ">=": return l >= r
                case "==": return l == r
                default: return l != r
                }
            }
        }
        return a.map { resolve($0, zoom: z) }
    }

    private static func splitZoomFilter(_ layer: [String: Any]) -> [[String: Any]] {
        guard let f = layer["filter"], hasZoom(f) else { return [layer] }
        let lo = (layer["minzoom"] as? NSNumber)?.doubleValue ?? 0
        let hi = (layer["maxzoom"] as? NSNumber)?.doubleValue ?? 24
        var t = Set<Double>(); thresholds(f, into: &t)
        let edges = [lo] + t.filter { $0 > lo && $0 < hi }.sorted() + [hi]
        var out: [[String: Any]] = []
        for k in 0..<(edges.count - 1) {
            var l = layer
            l["filter"] = resolve(f, zoom: edges[k])
            l["minzoom"] = edges[k]
            if edges[k + 1] < 24 { l["maxzoom"] = edges[k + 1] }
            if edges.count > 2 { l["id"] = "\(layer["id"] as? String ?? "layer")@z\(Int(edges[k]))" }
            out.append(l)
        }
        return out
    }

    static func build(from remote: URL) async throws -> URL {
        var r = URLRequest(url: remote)
        r.setValue(NaviUserAgent.value, forHTTPHeaderField: "User-Agent"); r.timeoutInterval = 20
        do {
            let (d, resp) = try await URLSession.shared.data(for: r)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            try patch(d).write(to: cacheURL, options: .atomic)
        } catch {
            if !FileManager.default.fileExists(atPath: cacheURL.path) { throw error }   // 无缓存才报错
        }
        return cacheURL
    }
}

/// 天气图标：箭头 + 数值整张绘制成图片（风 / 浪 / 海流用箭头，气压只有数值），不依赖地图字形。
enum WxIcon {
    private static func text(_ s: String, color: UIColor, halo: UIColor, at p: CGPoint, ctx: CGContext) {
        let f = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        let ns = s as NSString
        let size = ns.size(withAttributes: [.font: f])
        let rect = CGRect(x: p.x - size.width / 2, y: p.y, width: size.width, height: size.height)
        ns.draw(in: rect, withAttributes: [.font: f, .foregroundColor: halo, .strokeColor: halo, .strokeWidth: 8])
        ns.draw(in: rect, withAttributes: [.font: f, .foregroundColor: color])
    }

    static func arrow(_ label: String, toward deg: Double, color: UIColor, halo: UIColor) -> UIImage {
        let side: CGFloat = 44
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { r in
            let ctx = r.cgContext
            ctx.saveGState()
            ctx.translateBy(x: side / 2, y: 15); ctx.rotate(by: CGFloat(deg * .pi / 180))
            let a = UIBezierPath()
            a.move(to: CGPoint(x: 0, y: -12)); a.addLine(to: CGPoint(x: 6, y: 1)); a.addLine(to: CGPoint(x: 1.6, y: -1))
            a.addLine(to: CGPoint(x: 1.6, y: 12)); a.addLine(to: CGPoint(x: -1.6, y: 12)); a.addLine(to: CGPoint(x: -1.6, y: -1))
            a.addLine(to: CGPoint(x: -6, y: 1)); a.close()
            halo.setStroke(); a.lineWidth = 3; a.stroke(); color.setFill(); a.fill()
            ctx.restoreGState()
            text(label, color: color, halo: halo, at: CGPoint(x: side / 2, y: 28), ctx: ctx)
        }
    }

    static func label(_ s: String, color: UIColor, halo: UIColor) -> UIImage {
        let side: CGFloat = 44
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: 20)).image { r in
            text(s, color: color, halo: halo, at: CGPoint(x: side / 2, y: 2), ctx: r.cgContext)
        }
    }
}
