import Foundation

public struct Waypoint: Sendable, Equatable, Codable {
    public var name: String
    public var lat: Double
    public var lon: Double
    /// 可选计划转弯半径（海里 nm，来自 RTZ `<waypoint radius="...">` 或用户设定）。
    public var turnRadiusNm: Double?
    public init(name: String = "", lat: Double, lon: Double, turnRadiusNm: Double? = nil) {
        self.name = name; self.lat = lat; self.lon = lon; self.turnRadiusNm = turnRadiusNm
    }
}

public struct Route: Sendable, Equatable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var points: [Waypoint]
    public init(id: String = UUID().uuidString, name: String, points: [Waypoint]) { self.id = id; self.name = name; self.points = points }

    /// 反向航线：点序倒置，名称加「（反向）」，新 id。
    public func reversed() -> Route { Route(name: name + "（反向）", points: points.reversed()) }

    /// 沿航线按固定间隔取至多 `maxCount` 个采样点（含起点与终点），返回 (点, 自起点累计距离 m)。
    public func samples(maxCount: Int) -> [(wp: Waypoint, along: Double)] {
        guard points.count >= 2, maxCount >= 2 else { return points.map { ($0, 0) } }
        let total = totalMeters
        guard total > 0 else { return [(points[0], 0)] }
        var out: [(Waypoint, Double)] = []
        var acc = 0.0, idx = 0
        for k in 0..<maxCount {
            let target = total * Double(k) / Double(maxCount - 1)
            while idx < points.count - 2 {
                let seg = Geo.distanceMeters(points[idx].lat, points[idx].lon, points[idx + 1].lat, points[idx + 1].lon)
                if acc + seg >= target { break }
                acc += seg; idx += 1
            }
            let a = points[idx], b = points[idx + 1]
            let seg = max(Geo.distanceMeters(a.lat, a.lon, b.lat, b.lon), 1e-9)
            let f = min(1, max(0, (target - acc) / seg))
            out.append((Waypoint(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f), target))
        }
        return out
    }

    public var totalMeters: Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + Geo.distanceMeters($1.0.lat, $1.0.lon, $1.1.lat, $1.1.lon) }
    }
}

public enum RouteImportError: Error, Equatable {
    case tooLarge, notXML, zipNotSupported, noWaypoints, tooManyWaypoints, invalidCoordinate
}

/// GPX / RTZ 导入。文件一律当不可信输入：限制大小与点数、校验坐标范围、拒绝 DOCTYPE（防实体膨胀）。
/// 大圆航段；RTZ 的 `geometryType`（恒向线 / 大圆）v1 不区分，港内短航线两者差别可忽略。
public enum RouteImporter {
    public static let maxBytes = 5 * 1024 * 1024
    public static let maxPoints = 5000

    public static func parse(_ data: Data, fileName: String = "") throws -> [Route] {
        guard data.count <= maxBytes else { throw RouteImportError.tooLarge }
        if data.starts(with: [0x50, 0x4B]) { throw RouteImportError.zipNotSupported }   // PK：ZIP 封装的 RTZ，待 M7 的 ZIP 读取器
        // 整个文件按字节查 DTD / 实体声明（不再只看前 2 KB），并拒绝 UTF-16（交错 NUL 会躲过字节匹配）（审 P12）
        if data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE]) || data.prefix(4).contains(0) { throw RouteImportError.notXML }
        for needle in ["<!DOCTYPE", "<!doctype", "<!ENTITY", "<!entity"] where data.range(of: Data(needle.utf8)) != nil {
            throw RouteImportError.notXML
        }
        let h = Handler(fallbackName: (fileName as NSString).deletingPathExtension)
        let p = XMLParser(data: data)
        p.shouldResolveExternalEntities = false
        p.delegate = h
        let ok = p.parse()
        guard ok, h.failure == nil else { throw h.failure ?? .notXML }   // 截断 / 语法错误不得静默放行（审 P12）
        guard !h.routes.isEmpty else { throw RouteImportError.noWaypoints }
        return h.routes
    }

    private final class Handler: NSObject, XMLParserDelegate {
        var routes: [Route] = []
        var failure: RouteImportError?
        private var current: [Waypoint] = []
        private var routeName = ""
        private var inRoute = false          // gpx <rte> / <trk>、rtz <route> 内
        private var inPoint = false
        private var pointName = ""
        private var pointLat: Double?, pointLon: Double?
        private var pointRadiusNm: Double?
        private var text = ""
        private var total = 0
        private var inRouteInfo = false
        private var inTrk = false
        private let fallbackName: String
        init(fallbackName: String) { self.fallbackName = fallbackName }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            let n = name.lowercased().split(separator: ":").last.map(String.init) ?? name.lowercased()
            text = ""
            switch n {
            case "rte", "trkseg": inRoute = true; current = []; routeName = n == "rte" ? "" : routeName
            case "trk": routeName = ""; inTrk = true
            case "route": inRoute = true; current = []; routeName = ""
            case "routeinfo": inRouteInfo = true; if let rn = a["routeName"] { routeName = rn }
            case "rtept", "trkpt", "waypoint":
                guard inRoute else { return }
                inPoint = true; pointName = a["name"] ?? ""; pointLat = a["lat"].flatMap(Double.init); pointLon = a["lon"].flatMap(Double.init)
                pointRadiusNm = a["radius"].flatMap(Double.init).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }   // nan / inf / ≤0 视为未给（审核 N-10）
            case "position":
                if inPoint, let la = a["lat"].flatMap(Double.init), let lo = a["lon"].flatMap(Double.init) { pointLat = la; pointLon = lo }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters s: String) { if text.count < 512 { text += s } }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let n = name.lowercased().split(separator: ":").last.map(String.init) ?? name.lowercased()
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch n {
            case "name": if inPoint { pointName = t } else if (inRoute || inTrk) && routeName.isEmpty { routeName = t }
            case "trk": inTrk = false
            case "rtept", "trkpt", "waypoint":
                guard inPoint else { return }
                inPoint = false
                guard let la = pointLat, let lo = pointLon, (-90...90).contains(la), (-180...180).contains(lo) else {
                    failure = .invalidCoordinate; parser.abortParsing(); return
                }
                total += 1
                if total > RouteImporter.maxPoints { failure = .tooManyWaypoints; parser.abortParsing(); return }
                current.append(Waypoint(name: pointName, lat: la, lon: lo, turnRadiusNm: pointRadiusNm))
                pointRadiusNm = nil
            case "rte", "trkseg", "route":
                if inRoute, current.count >= 2 {
                    routes.append(Route(name: routeName.isEmpty ? (fallbackName.isEmpty ? "航线 \(routes.count + 1)" : fallbackName) : routeName, points: current))
                }
                inRoute = false; current = []
            case "routeinfo": inRouteInfo = false
            default: break
            }
        }
    }
}
