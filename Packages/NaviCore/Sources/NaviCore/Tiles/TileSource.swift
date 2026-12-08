import Foundation

public enum TileProjection: String, Sendable, Codable, CaseIterable {
    case webMercator          // EPSG:3857，直连
    case mercator3395         // EPSG:3395 椭球墨卡托，需重投影
    case geographic4326       // ArcGIS 经纬度切片（EPSG:4326），需重投影
}

public enum TileSourceError: Error, Equatable, Sendable {
    case empty
    case invalidURL
    case insecureScheme              // 公网源必须 HTTPS（ATS 不开 ArbitraryLoads）
    case forbiddenDomain(String)     // GCJ-02 / BD-09 坐标系域名
    case unknownPlaceholder(String)
    case missingCoordinates          // 模板里没有 {z}{x}{y} / {q} / {bbox}
    case missingKey                  // 用了 {key} 但没有提供
}

/// 用户或目录描述的一个瓦片源。`{key}` 只在 `resolve` 时注入，不落盘。
public struct TileSourceSpec: Sendable, Equatable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var urlTemplate: String
    public var projection: TileProjection = .webMercator
    public var minZoom = 0
    public var maxZoom = 19
    public var opacity = 1.0
    public var tileSize = 256
    public var attribution = ""
    public var userAgent: String?
    public var referer: String?

    public init(id: String, name: String, urlTemplate: String, projection: TileProjection = .webMercator,
                minZoom: Int = 0, maxZoom: Int = 19, opacity: Double = 1.0, tileSize: Int = 256,
                attribution: String = "", userAgent: String? = nil, referer: String? = nil) {
        self.id = id; self.name = name; self.urlTemplate = urlTemplate; self.projection = projection
        self.minZoom = minZoom; self.maxZoom = maxZoom; self.opacity = opacity; self.tileSize = tileSize
        self.attribution = attribution; self.userAgent = userAgent; self.referer = referer
    }
}

/// 展开后可直接交给 MapLibre 的描述。
public struct ResolvedTiles: Sendable, Equatable {
    public var urls: [String]       // {s} 已展开；{z}{x}{y}、{quadkey}、{bbox-epsg-3857} 保留给 MapLibre
    public var tms: Bool            // 模板含 {-y}
    public init(urls: [String], tms: Bool) { self.urls = urls; self.tms = tms }
}

public enum TileTemplate {
    /// GCJ-02 / BD-09 坐标系的地图域名：直接拒绝（SPEC：坐标系守卫）。
    static let forbiddenSuffixes = ["amap.com", "autonavi.com", "gtimg.com", "map.qq.com", "baidu.com", "bdimg.com", "bdstatic.com"]

    /// 私网、回环、`.local`：允许明文 http。
    public static func isLocalHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h == "::1" || h.hasSuffix(".local") || h.hasSuffix(".localhost") { return true }
        let p = h.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
        return p[0] == 127 || p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
    }

    static let known: Set<String> = ["z", "x", "y", "-y", "s", "q", "key", "bbox"]
    /// `{s}` 模板里常见的单字符子域名展开；形如 `{s}` 无明确列表时用 a/b/c。
    static let defaultSubdomains = ["a", "b", "c"]

    public static func resolve(_ spec: TileSourceSpec, key: String? = nil, subdomains: [String]? = nil) throws -> ResolvedTiles {
        let t = spec.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw TileSourceError.empty }
        // 占位符体检
        var names: [String] = []
        var rest = Substring(t)
        while let o = rest.firstIndex(of: "{") {
            guard let c = rest[o...].firstIndex(of: "}") else { throw TileSourceError.invalidURL }
            names.append(String(rest[rest.index(after: o)..<c]))
            rest = rest[rest.index(after: c)...]
        }
        for n in names where !known.contains(n) { throw TileSourceError.unknownPlaceholder(n) }
        let hasXYZ = names.contains("z") && names.contains("x") && (names.contains("y") || names.contains("-y"))
        guard hasXYZ || names.contains("q") || names.contains("bbox") else { throw TileSourceError.missingCoordinates }
        if names.contains("key"), (key ?? "").isEmpty { throw TileSourceError.missingKey }

        // 主机检查（占位符替换成占位值后再解析）
        let probe = t.replacingOccurrences(of: "{s}", with: "a").replacingOccurrences(of: "{key}", with: "k")
            .replacingOccurrences(of: "{z}", with: "0").replacingOccurrences(of: "{x}", with: "0")
            .replacingOccurrences(of: "{-y}", with: "0").replacingOccurrences(of: "{y}", with: "0")
            .replacingOccurrences(of: "{q}", with: "0").replacingOccurrences(of: "{bbox}", with: "0,0,0,0")
        guard let comps = URLComponents(string: probe), let scheme = comps.scheme?.lowercased(),
              let host = comps.host, scheme == "http" || scheme == "https" else { throw TileSourceError.invalidURL }
        let hl = host.lowercased()
        if forbiddenSuffixes.contains(where: { hl == $0 || hl.hasSuffix("." + $0) }) { throw TileSourceError.forbiddenDomain(host) }
        if scheme == "http", !isLocalHost(host) { throw TileSourceError.insecureScheme }

        // 转 MapLibre 语法
        var u = t.replacingOccurrences(of: "{q}", with: "{quadkey}").replacingOccurrences(of: "{bbox}", with: "{bbox-epsg-3857}")
        let tms = u.contains("{-y}")
        u = u.replacingOccurrences(of: "{-y}", with: "{y}")
        if let k = key {
            // 密钥里的 & # 空格等会改写 URL 结构：按查询值字符集做 percent-encode（审核 N-26）
            let enc = k.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? k
            u = u.replacingOccurrences(of: "{key}", with: enc)
        }
        if u.contains("{s}") {
            let subs = subdomains ?? defaultSubdomains
            return ResolvedTiles(urls: subs.map { u.replacingOccurrences(of: "{s}", with: $0) }, tms: tms)
        }
        return ResolvedTiles(urls: [u], tms: tms)
    }
}
