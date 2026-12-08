import UIKit
import NaviCore

/// 3395 / 4326 重投影拦截层。MapLibre 对 `reproj.navi.invalid/<源ID>/<z>/<x>/<y>.png` 的请求交给本协议：
/// 取同级源瓦片 → `Reproject.render` 重采样为 3857 → 回传 PNG。
/// 必须在创建第一个 `MLNMapView` 之前注册（见 `NaviCopilotApp.init`）。
final class TileInterceptor: URLProtocol {
    static let host = "reproj.navi.invalid"

    struct Entry: Sendable {
        var urls: [String]; var tms: Bool; var projection: TileProjection
        var tileSize: Int; var userAgent: String; var referer: String?
        var mbtiles: MBTiles? = nil          // 本地 MBTiles：直接读库，不走网络
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var registry: [String: Entry] = [:]
    static func register(id: String, _ e: Entry) { lock.lock(); registry[id] = e; lock.unlock() }
    static func entry(_ id: String) -> Entry? { lock.lock(); defer { lock.unlock() }; return registry[id] }

    /// 交给 MapLibre 的瓦片 URL 模板。
    static func template(id: String) -> String { "https://\(host)/\(id)/{z}/{x}/{y}.png" }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.protocolClasses = (c.protocolClasses ?? []).filter { $0 != TileInterceptor.self }
        return URLSession(configuration: c)
    }()

    private var work: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return fail(400) }   // fail 不再强解 request.url
        let parts = url.path.split(separator: "/").map(String.init)           // [id, z, x, y.png]
        guard parts.count == 4, let z = Int(parts[1]), let x = Int(parts[2]),
              let y = Int(parts[3].replacingOccurrences(of: ".png", with: "")),
              let e = Self.entry(parts[0]) else { return fail(404) }
        // 坐标范围校验：越界会令 1 << z 溢出 / 除零（审 P11）
        guard (0...22).contains(z), x >= 0, y >= 0, x < (1 << z), y < (1 << z) else { return fail(400) }
        let target = TileMath.XYZ(z: z, x: x, y: y)
        if let mb = e.mbtiles {
            guard let d = mb.tile(z: z, x: x, y: y) else { return fail(404) }
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": MBTiles.mimeType(of: d), "Cache-Control": "max-age=3600"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .allowedInMemoryOnly)
            client?.urlProtocol(self, didLoad: d)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        work = Task { [weak self] in
            let png = await Self.compose(target, e)
            guard let self, !Task.isCancelled else { return }
            guard let png else { return self.fail(502) }
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "image/png", "Cache-Control": "max-age=3600"])!
            self.client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .allowedInMemoryOnly)
            self.client?.urlProtocol(self, didLoad: png)
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() { work?.cancel() }

    private func fail(_ code: Int) {
        let resp = HTTPURLResponse(url: request.url ?? URL(string: "about:blank")!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    // MARK: - 合成

    private static func compose(_ target: TileMath.XYZ, _ e: Entry) async -> Data? {
        let size = e.tileSize
        guard (64...1024).contains(size) else { return nil }
        let needed = Reproject.sourceTiles(target: target, size: size, projection: e.projection)
        var buffers: [TileMath.XYZ: [UInt8]] = [:]
        await withTaskGroup(of: (TileMath.XYZ, [UInt8]?).self) { g in
            for t in needed { g.addTask { (t, await fetch(t, e)) } }
            for await (t, b) in g { if let b { buffers[t] = b } }
        }
        #if DEBUG
        NSLog("[TileInterceptor] %d/%d/%d 需 %d 块源瓦片，取到 %d", target.z, target.x, target.y, needed.count, buffers.count)
        #endif
        if Task.isCancelled || buffers.isEmpty { return nil }
        let out = Reproject.render(target: target, size: size, projection: e.projection) { buffers[$0] }
        return encodePNG(out, size: size)
    }

    private static func fetch(_ t: TileMath.XYZ, _ e: Entry) async -> [UInt8]? {
        guard !e.urls.isEmpty else { return nil }
        let template = e.urls[(t.x &+ t.y) % e.urls.count]
        guard let url = URL(string: TileMath.fill(template, t, tms: e.tms)) else { return nil }
        var r = URLRequest(url: url)
        r.setValue(e.userAgent, forHTTPHeaderField: "User-Agent")
        if let ref = e.referer { r.setValue(ref, forHTTPHeaderField: "Referer") }
        guard let (data, resp) = try? await session.data(for: r),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return decodeRGBA(data, size: e.tileSize)
    }

    private static func decodeRGBA(_ data: Data, size: Int) -> [UInt8]? {
        guard let cg = UIImage(data: data)?.cgImage else { return nil }
        var buf = [UInt8](repeating: 0, count: size * size * 4)
        let ok = buf.withUnsafeMutableBytes { p -> Bool in
            guard let ctx = CGContext(data: p.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        return ok ? buf : nil
    }

    private static func encodePNG(_ rgba: [UInt8], size: Int) -> Data? {
        var buf = rgba
        let img: CGImage? = buf.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        return img.flatMap { UIImage(cgImage: $0).pngData() }
    }
}
