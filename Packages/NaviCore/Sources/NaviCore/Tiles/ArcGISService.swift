import Foundation

public enum ArcGISError: Error, Equatable, Sendable {
    case notJSON
    case notCached                       // 无 tileInfo / singleFusedMapCache = false（动态服务）
    case unsupportedSpatialReference(Int)
    case unsupportedOrigin               // 原点与假设不符
    case levelMismatch                   // LOD 编号与标准 z 不一致
    case invalidURL
}

/// 解析 ArcGIS MapServer 的 `?f=json`，生成瓦片源描述。仅支持标准全球切片方案，其余明确拒绝而不是猜。
public enum ArcGISService {
    public static func parse(baseURL: String, json: Data, id: String? = nil) throws -> TileSourceSpec {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { throw ArcGISError.notJSON }
        guard let info = root["tileInfo"] as? [String: Any], (root["singleFusedMapCache"] as? Bool) != false,
              let lods = info["lods"] as? [[String: Any]], !lods.isEmpty else { throw ArcGISError.notCached }
        let sr = info["spatialReference"] as? [String: Any]
        let wkid = (sr?["latestWkid"] as? Int) ?? (sr?["wkid"] as? Int) ?? 0
        let size = (info["cols"] as? Int) ?? 256
        guard let origin = info["origin"] as? [String: Any], let ox = (origin["x"] as? Double), let oy = (origin["y"] as? Double) else {
            throw ArcGISError.unsupportedOrigin
        }
        let world = 2 * Double.pi * Mercator.a
        let proj: TileProjection, res0: Double
        switch wkid {
        case 3857, 102100, 102113:
            guard abs(ox + world / 2) < 1, abs(oy - world / 2) < 1 else { throw ArcGISError.unsupportedOrigin }
            proj = .webMercator; res0 = world / Double(size)
        case 3395:
            guard abs(ox + world / 2) < 1, abs(oy - world / 2) < 1 else { throw ArcGISError.unsupportedOrigin }
            proj = .mercator3395; res0 = world / Double(size)
        case 4326:
            guard abs(ox + 180) < 1e-6, abs(oy - 90) < 1e-6 else { throw ArcGISError.unsupportedOrigin }
            proj = .geographic4326; res0 = 360.0 / Double(2 * size)
        default: throw ArcGISError.unsupportedSpatialReference(wkid)
        }
        var levels: [Int] = []
        for l in lods {
            guard let lv = l["level"] as? Int, let r = l["resolution"] as? Double, r > 0 else { throw ArcGISError.levelMismatch }
            let z = (log2(res0 / r)).rounded()
            guard Int(z) == lv, abs(res0 / pow(2, z) / r - 1) < 1e-6 else { throw ArcGISError.levelMismatch }
            levels.append(lv)
        }
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let q = base.firstIndex(of: "?") { base = String(base[..<q]) }
        while base.hasSuffix("/") { base.removeLast() }
        guard let u = URL(string: base), u.scheme != nil, u.host != nil else { throw ArcGISError.invalidURL }
        let name = (root["mapName"] as? String) ?? (root["documentInfo"] as? [String: Any])?["Title"] as? String ?? u.lastPathComponent
        return TileSourceSpec(id: id ?? "arcgis-" + String(abs(base.hashValue) % 100_000_000), name: name,
                              urlTemplate: base + "/tile/{z}/{y}/{x}", projection: proj,
                              minZoom: levels.min() ?? 0, maxZoom: levels.max() ?? 19, tileSize: size)
    }

    /// 读取服务信息所用的地址。
    public static func infoURL(_ baseURL: String) -> URL? {
        var b = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let q = b.firstIndex(of: "?") { b = String(b[..<q]) }
        return URL(string: b + "?f=json")
    }
}
