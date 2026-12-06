import Foundation

public enum WMSError: Error, Equatable, Sendable { case invalidBase, noLayers }

/// 由 WMS 服务地址 + 图层名生成瓦片模板。固定请求 EPSG:3857，
/// 1.3.0 下 3857 为 x,y 轴序（不会像 EPSG:4326 那样纬度在前），所以可直接使用 `{bbox}`。
public enum WMSBuilder {
    public static func template(base: String, layers: String, version: String = "1.3.0",
                                format: String = "image/png", styles: String = "", tileSize: Int = 256) throws -> String {
        let ls = layers.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !ls.isEmpty else { throw WMSError.noLayers }
        guard var c = URLComponents(string: base.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme != nil, c.host != nil else { throw WMSError.invalidBase }
        // 去掉用户可能粘贴进来的 GetMap 固定参数，保留其余（如 map=、token 之类服务器自有参数）
        let drop: Set<String> = ["service", "request", "version", "layers", "styles", "format", "transparent",
                                 "srs", "crs", "width", "height", "bbox"]
        var items = (c.queryItems ?? []).filter { !drop.contains($0.name.lowercased()) }
        let srsKey = version == "1.3.0" ? "CRS" : "SRS"
        items += [("SERVICE", "WMS"), ("VERSION", version), ("REQUEST", "GetMap"), ("LAYERS", ls.joined(separator: ",")),
                  ("STYLES", styles), ("FORMAT", format), ("TRANSPARENT", "true"), (srsKey, "EPSG:3857"),
                  ("WIDTH", String(tileSize)), ("HEIGHT", String(tileSize))].map { URLQueryItem(name: $0.0, value: $0.1) }
        c.queryItems = items
        guard let s = c.string else { throw WMSError.invalidBase }
        return s + "&BBOX={bbox}"
    }
}
