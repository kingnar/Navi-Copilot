import Foundation

/// 把 EPSG:3395（椭球墨卡托）或 ArcGIS 式 EPSG:4326 切片重采样为 Web Mercator（3857）瓦片。
/// 纯计算、无平台依赖：像素缓冲为 RGBA8（预乘），瓦片边长 `size`。
///
/// 约定（写入 SPEC 的假设，实测前保持）：
/// - 3395：与 3857 同瓦片网格范围（±πa 见方），仅纵向按椭球公式拉伸；同级 z 的源瓦片。
/// - 4326：第 z 级 2^(z+1) 列 × 2^z 行，左上角 (−180°, 90°)（ArcGIS 2:1 经纬度切片常见布局）。
public enum Reproject {
    public typealias Tile = TileMath.XYZ

    static let world = 2 * Double.pi * Mercator.a

    /// 目标瓦片每列 / 每行像素中心在源「世界像素」坐标系中的位置（同级 z）。
    /// 对这两种投影，u 只取决于列、v 只取决于行（可分离）。
    public static func sourceAxes(target t: Tile, size: Int, projection: TileProjection) -> (u: [Double], v: [Double]) {
        let (minX, _, _, maxY) = TileMath.bbox3857(t)
        let step = world / Double(1 << t.z) / Double(size)
        let n = Double(1 << t.z) * Double(size)          // 源世界高度（像素）
        var us = [Double](repeating: 0, count: size), vs = us
        for i in 0..<size {
            let mx = minX + (Double(i) + 0.5) * step
            switch projection {
            case .webMercator, .mercator3395: us[i] = (mx + world / 2) / world * n
            case .geographic4326: us[i] = (mx / Mercator.a * 180 / .pi + 180) / 360 * 2 * n
            }
        }
        for j in 0..<size {
            let my = maxY - (Double(j) + 0.5) * step
            let lat = Mercator.lat(fromY3857: my)
            switch projection {
            case .webMercator: vs[j] = (world / 2 - my) / world * n
            case .mercator3395: vs[j] = (world / 2 - Mercator.y3395(latDeg: lat)) / world * n
            case .geographic4326: vs[j] = (90 - lat) / 180 * n
            }
        }
        return (us, vs)
    }

    /// 合成这块目标瓦片所需的源瓦片（含双线性邻域）。
    public static func sourceTiles(target t: Tile, size: Int, projection: TileProjection) -> [Tile] {
        let (us, vs) = sourceAxes(target: t, size: size, projection: projection)
        let cols = projection == .geographic4326 ? (2 << t.z) : (1 << t.z), rows = 1 << t.z
        func range(_ a: [Double], _ maxIdx: Int) -> ClosedRange<Int> {
            // 双线性取样点为 floor(u−0.5) 与其后一像素
            let lo = Int(((a.min() ?? 0) - 0.5).rounded(.down)) / size
            let hi = (Int(((a.max() ?? 0) - 0.5).rounded(.down)) + 1) / size
            return max(0, min(lo, maxIdx))...max(0, min(hi, maxIdx))
        }
        let xr = range(us, cols - 1), yr = range(vs, rows - 1)
        return yr.flatMap { y in xr.map { Tile(z: t.z, x: $0, y: y) } }
    }

    /// 重采样。`fetch` 返回源瓦片的 RGBA8（size×size×4），缺失返回 nil（该处输出透明）。
    public static func render(target t: Tile, size: Int, projection: TileProjection,
                              fetch: (Tile) -> [UInt8]?) -> [UInt8] {
        let (us, vs) = sourceAxes(target: t, size: size, projection: projection)
        let cols = projection == .geographic4326 ? (2 << t.z) : (1 << t.z), rows = 1 << t.z
        var cache: [Int: [UInt8]?] = [:]
        func pixel(_ px: Int, _ py: Int) -> (Double, Double, Double, Double) {
            guard px >= 0, py >= 0, px < cols * size, py < rows * size else { return (0, 0, 0, 0) }
            let key = (py / size) * cols + px / size
            let buf: [UInt8]?
            if let c = cache[key] { buf = c } else {
                buf = fetch(Tile(z: t.z, x: px / size, y: py / size)); cache[key] = buf
            }
            guard let b = buf else { return (0, 0, 0, 0) }
            let o = ((py % size) * size + px % size) * 4
            return (Double(b[o]), Double(b[o + 1]), Double(b[o + 2]), Double(b[o + 3]))
        }
        var out = [UInt8](repeating: 0, count: size * size * 4)
        for j in 0..<size {
            let fy = vs[j] - 0.5, y0 = Int(fy.rounded(.down)), wy = fy - Double(y0)
            for i in 0..<size {
                let fx = us[i] - 0.5, x0 = Int(fx.rounded(.down)), wx = fx - Double(x0)
                let p00 = pixel(x0, y0), p10 = pixel(x0 + 1, y0), p01 = pixel(x0, y0 + 1), p11 = pixel(x0 + 1, y0 + 1)
                let o = (j * size + i) * 4
                func mix(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> UInt8 {
                    UInt8(max(0, min(255, ((a * (1 - wx) + b * wx) * (1 - wy) + (c * (1 - wx) + d * wx) * wy).rounded())))
                }
                out[o] = mix(p00.0, p10.0, p01.0, p11.0); out[o + 1] = mix(p00.1, p10.1, p01.1, p11.1)
                out[o + 2] = mix(p00.2, p10.2, p01.2, p11.2); out[o + 3] = mix(p00.3, p10.3, p01.3, p11.3)
            }
        }
        return out
    }
}
