import Foundation
import Observation
import NaviCore

struct ActiveLayer: Codable, Identifiable, Equatable {
    var spec: TileSourceSpec
    var isCustom: Bool
    /// 底图（互斥）还是叠加层。
    var isBase = false
    /// 自定义源关掉时不删除，只是停用；内置源关掉即移除。
    var enabled = true
    var id: String { spec.id }

    init(spec: TileSourceSpec, isCustom: Bool, isBase: Bool = false, enabled: Bool = true) {
        self.spec = spec; self.isCustom = isCustom; self.isBase = isBase; self.enabled = enabled
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        spec = try c.decode(TileSourceSpec.self, forKey: .spec)
        isCustom = try c.decode(Bool.self, forKey: .isCustom)
        isBase = try c.decodeIfPresent(Bool.self, forKey: .isBase) ?? (TileCatalog.all.first { $0.id == spec.id }?.isBase ?? false)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

/// 已启用的瓦片图层与自定义源。密钥不在这里，走 Keychain。
/// 规则：底图互斥（含 App 内置的矢量底图——选了任何一个底图，其余自动关闭）；叠加层不互斥，自由叠在底图上。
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
            do { layers = Self.normalized(try JSONDecoder().decode([ActiveLayer].self, from: d)); return }
            catch { NSLog("[TileLayerStore] tileLayersJSON 解码失败：%@", String(describing: error)) }
        }
        #endif
        if let d = UserDefaults.standard.data(forKey: "tileLayers"), let l = try? JSONDecoder().decode([ActiveLayer].self, from: d) { layers = Self.normalized(l) }
        else { layers = [] }
    }

    /// 旧版本可能同时开着多个「底图」类图层：只保留最后一个启用的。
    private static func normalized(_ l: [ActiveLayer]) -> [ActiveLayer] {
        var out = l
        let enabledBases = out.indices.filter { out[$0].isBase && out[$0].enabled }
        for i in enabledBases.dropLast() {
            if out[i].isCustom { out[i].enabled = false } else { out[i].enabled = false }
        }
        return out.filter { $0.isCustom || $0.enabled }
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(layers), forKey: "tileLayers") }

    func isOn(_ id: String) -> Bool { layers.contains { $0.id == id && $0.enabled } }
    /// 当前启用的栅格底图（nil = 用上方的矢量 / 离线底图）。
    var baseLayer: ActiveLayer? { layers.first { $0.isBase && $0.enabled } }
    var activeLayers: [ActiveLayer] { layers.filter(\.enabled) }

    /// 叠加层开关。
    func toggleOverlay(_ spec: TileSourceSpec, custom: Bool = false) {
        if let i = layers.firstIndex(where: { $0.id == spec.id }) {
            if custom { layers[i].enabled.toggle() } else { layers.remove(at: i) }
        } else { layers.append(ActiveLayer(spec: spec, isCustom: custom)) }
    }

    /// 关掉所有栅格底图（切回矢量 / 离线底图时用）。
    func clearBase() {
        for i in layers.indices where layers[i].isBase && layers[i].enabled { layers[i].enabled = false }
        layers.removeAll { $0.isBase && !$0.isCustom && !$0.enabled }
    }

    /// 选定栅格底图：其余底图（包括矢量底图，由调用方另行处理）自动关闭。
    func selectBase(_ spec: TileSourceSpec, custom: Bool = false) {
        clearBase()
        if let i = layers.firstIndex(where: { $0.id == spec.id }) { layers[i].isBase = true; layers[i].enabled = true; layers[i].spec = spec }
        else { layers.insert(ActiveLayer(spec: spec, isCustom: custom, isBase: true), at: 0) }
    }

    /// 自定义源：保存（新建或修改），并指定它是底图还是叠加层。
    func upsertCustom(_ spec: TileSourceSpec, isBase: Bool) {
        if let i = layers.firstIndex(where: { $0.id == spec.id }), layers[i].isBase == isBase { layers[i].spec = spec; return }   // 只是编辑：不改变启用状态
        if isBase { selectBase(spec, custom: true); return }
        if let i = layers.firstIndex(where: { $0.id == spec.id }) { layers[i].spec = spec; layers[i].isBase = false }
        else { layers.append(ActiveLayer(spec: spec, isCustom: true)) }
    }

    /// 自定义源改类型（底图 ↔ 叠加）。改成底图且它正开着时，立即成为当前底图。
    func setCustomRole(_ id: String, base: Bool) {
        guard let i = layers.firstIndex(where: { $0.id == id && $0.isCustom }) else { return }
        if base { selectBase(layers[i].spec, custom: true) } else { layers[i].isBase = false }
    }

    /// 导入 MBTiles：复制进 Application Support，读元数据后加为自定义叠加层。
    func importMBTiles(from url: URL) throws {
        let spec = try MBTilesLibrary.importFile(url)
        upsertCustom(spec, isBase: false)
    }

    func removeCustom(_ spec: TileSourceSpec) {
        layers.removeAll { $0.id == spec.id }
        if spec.urlTemplate.hasPrefix(MBTilesLibrary.scheme) { MBTilesLibrary.deleteFile(spec.urlTemplate) }
        Keychain.set("", for: spec.id)   // 同步清掉该自定义源的密钥，避免成为 Keychain 孤儿（审核 C-10）
    }

    func setOpacity(_ id: String, _ v: Double) {
        if let i = layers.firstIndex(where: { $0.id == id }) { layers[i].spec.opacity = v }
    }

    func key(for id: String) -> String? { Keychain.get(id) }
    func setKey(_ k: String, for id: String) { Keychain.set(k, for: id) }

    /// 展开成 MapLibre 可用的描述；失败的记入 `errors` 并跳过。
    func resolved() -> [(spec: TileSourceSpec, tiles: ResolvedTiles, isBase: Bool)] {
        var out: [(TileSourceSpec, ResolvedTiles, Bool)] = []
        var errs: [String: String] = [:]
        for l in activeLayers.filter(\.isBase) + activeLayers.filter({ !$0.isBase }) {
            if l.spec.urlTemplate.hasPrefix(MBTilesLibrary.scheme) {
                do {
                    let mb = try MBTilesLibrary.open(l.spec.urlTemplate)
                    TileInterceptor.register(id: l.id, .init(urls: [], tms: false, projection: .webMercator, tileSize: l.spec.tileSize,
                                                             userAgent: "", referer: nil, mbtiles: mb))
                    out.append((l.spec, ResolvedTiles(urls: [TileInterceptor.template(id: l.id)], tms: false), l.isBase))
                } catch { errs[l.id] = "MBTiles 无法打开：文件缺失或已损坏" }
                continue
            }
            do { out.append((l.spec, try TileTemplate.resolve(l.spec, key: Keychain.get(l.id), subdomains: TileCatalog.subdomains(for: l.id)), l.isBase)) }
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
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue(spec.userAgent ?? userAgent, forHTTPHeaderField: "User-Agent")
            if let ref = spec.referer { req.setValue(ref, forHTTPHeaderField: "Referer") }
            // 带密钥的瓦片 URL 不得进入共享 URLCache 落盘（审核 C-09）：用无缓存的临时会话
            let cfg = URLSessionConfiguration.ephemeral
            cfg.urlCache = nil; cfg.requestCachePolicy = .reloadIgnoringLocalCacheData; cfg.timeoutIntervalForRequest = 15
            let session = URLSession(configuration: cfg)
            defer { session.finishTasksAndInvalidate() }
            let (data, resp) = try await session.data(for: req)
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
