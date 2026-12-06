import Foundation
import Observation
import NaviCore

struct ActiveLayer: Codable, Identifiable, Equatable {
    var spec: TileSourceSpec
    var isCustom: Bool
    var id: String { spec.id }
}

/// 已启用的瓦片图层（自下而上）与自定义源。密钥不在这里，走 Keychain。
@MainActor
@Observable
final class TileLayerStore {
    var layers: [ActiveLayer] { didSet { save() } }
    /// 解析 / 守卫失败的原因（按图层 id）。
    private(set) var errors: [String: String] = [:]

    init() {
        #if DEBUG
        // 验收钩子：`-tileLayersJSON '<JSON>'` 启动参数可直接注入图层（仅 DEBUG 构建）。
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-tileLayersJSON"), i + 1 < args.count, let d = args[i + 1].data(using: .utf8) {
            do { layers = try JSONDecoder().decode([ActiveLayer].self, from: d); return }
            catch { NSLog("[TileLayerStore] tileLayersJSON 解码失败：%@", String(describing: error)) }
        }
        #endif
        if let d = UserDefaults.standard.data(forKey: "tileLayers"), let l = try? JSONDecoder().decode([ActiveLayer].self, from: d) { layers = l }
        else { layers = [] }
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(layers), forKey: "tileLayers") }

    func isOn(_ id: String) -> Bool { layers.contains { $0.id == id } }

    func toggle(_ spec: TileSourceSpec, custom: Bool = false) {
        if let i = layers.firstIndex(where: { $0.id == spec.id }) { layers.remove(at: i) }
        else { layers.append(ActiveLayer(spec: spec, isCustom: custom)) }
    }

    func upsertCustom(_ spec: TileSourceSpec) {
        if let i = layers.firstIndex(where: { $0.id == spec.id }) { layers[i].spec = spec } else { layers.append(ActiveLayer(spec: spec, isCustom: true)) }
    }

    /// 导入 MBTiles：复制进 Application Support，读元数据后加为自定义图层。
    func importMBTiles(from url: URL) throws {
        let spec = try MBTilesLibrary.importFile(url)
        upsertCustom(spec)
    }

    func removeCustom(_ spec: TileSourceSpec) {
        layers.removeAll { $0.id == spec.id }
        if spec.urlTemplate.hasPrefix(MBTilesLibrary.scheme) { MBTilesLibrary.deleteFile(spec.urlTemplate) }
    }

    func setOpacity(_ id: String, _ v: Double) {
        if let i = layers.firstIndex(where: { $0.id == id }) { layers[i].spec.opacity = v }
    }

    func key(for id: String) -> String? { Keychain.get(id) }
    func setKey(_ k: String, for id: String) { Keychain.set(k, for: id) }

    /// 展开成 MapLibre 可用的描述；失败的记入 `errors` 并跳过。
    func resolved() -> [(spec: TileSourceSpec, tiles: ResolvedTiles)] {
        var out: [(TileSourceSpec, ResolvedTiles)] = []
        var errs: [String: String] = [:]
        for l in layers {
            if l.spec.urlTemplate.hasPrefix(MBTilesLibrary.scheme) {
                do {
                    let mb = try MBTilesLibrary.open(l.spec.urlTemplate)
                    TileInterceptor.register(id: l.id, .init(urls: [], tms: false, projection: .webMercator, tileSize: l.spec.tileSize,
                                                             userAgent: "", referer: nil, mbtiles: mb))
                    out.append((l.spec, ResolvedTiles(urls: [TileInterceptor.template(id: l.id)], tms: false)))
                } catch { errs[l.id] = "MBTiles 无法打开：文件缺失或已损坏" }
                continue
            }
            do { out.append((l.spec, try TileTemplate.resolve(l.spec, key: Keychain.get(l.id), subdomains: TileCatalog.subdomains(for: l.id)))) }
            catch { errs[l.id] = Self.describe(error) }
        }
        errors = errs
        return out
    }

    nonisolated static func describe(_ e: Error) -> String {
        switch e as? TileSourceError {
        case .empty: "地址为空"
        case .invalidURL: "地址格式不对"
        case .insecureScheme: "公网源必须使用 HTTPS（仅局域网 / 本机允许 http）"
        case .forbiddenDomain(let h): "已拒绝 \(h)：该服务使用 GCJ-02 / BD-09 偏移坐标，会让海图错位"
        case .unknownPlaceholder(let p): "不支持的占位符 {\(p)}"
        case .missingCoordinates: "缺少 {z}{x}{y}、{q} 或 {bbox}"
        case .missingKey: "用到了 {key}，请先填入密钥"
        case nil: e.localizedDescription
        }
    }
}

/// 「测试」按钮：取视野中心的一块瓦片，报告 HTTP 状态、耗时、类型和预览。
struct TileProbeResult {
    var status: Int?
    var millis: Int
    var contentType: String?
    var bytes: Int
    var image: Data?
    var message: String
}

enum TileProbe {
    static func run(_ spec: TileSourceSpec, key: String?, lat: Double, lon: Double, zoom: Int, userAgent: String) async -> TileProbeResult {
        let started = ContinuousClock.now
        func ms() -> Int { Int(started.duration(to: .now).inSeconds * 1000) }
        do {
            let r = try TileTemplate.resolve(spec, key: key, subdomains: TileCatalog.subdomains(for: spec.id))
            let z = min(max(zoom, spec.minZoom), spec.maxZoom)
            let t = TileMath.tile(latDeg: lat, lonDeg: lon, z: z)
            guard let url = URL(string: TileMath.fill(r.urls[0], t, tms: r.tms)) else { return .init(status: nil, millis: ms(), contentType: nil, bytes: 0, image: nil, message: "地址无法解析") }
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.setValue(spec.userAgent ?? userAgent, forHTTPHeaderField: "User-Agent")
            if let ref = spec.referer { req.setValue(ref, forHTTPHeaderField: "Referer") }
            let (data, resp) = try await URLSession.shared.data(for: req)
            let h = resp as? HTTPURLResponse
            let code = h?.statusCode ?? 0
            let ct = h?.value(forHTTPHeaderField: "Content-Type")
            var msg = "z\(t.z)/\(t.x)/\(t.y)"
            switch code {
            case 200: msg += (ct?.hasPrefix("image") == true) ? "：成功" : "：返回的不是图片，请检查地址 / 密钥"
            case 401, 403: msg += "：被拒绝（\(code)）。常见原因：密钥无效或类型不对、缺 Referer / User-Agent、域名未授权"
            case 404: msg += "：404，该级别或位置没有瓦片，或地址有误"
            case 429: msg += "：429，请求过于频繁"
            default: msg += "：HTTP \(code)"
            }
            return .init(status: code, millis: ms(), contentType: ct, bytes: data.count, image: ct?.hasPrefix("image") == true ? data : nil, message: msg)
        } catch let e as TileSourceError {
            return .init(status: nil, millis: ms(), contentType: nil, bytes: 0, image: nil, message: TileLayerStore.describe(e))
        } catch {
            return .init(status: nil, millis: ms(), contentType: nil, bytes: 0, image: nil, message: "网络错误：\(error.localizedDescription)")
        }
    }
}
