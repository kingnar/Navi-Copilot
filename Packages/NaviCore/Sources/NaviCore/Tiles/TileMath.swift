import Foundation

/// 瓦片坐标换算与「测试按钮」用的 URL 填充。
public enum TileMath {
    public struct XYZ: Sendable, Hashable {
        public var z: Int; public var x: Int; public var y: Int
        public init(z: Int, x: Int, y: Int) { self.z = z; self.x = x; self.y = y }
    }

    public static func tile(latDeg: Double, lonDeg: Double, z: Int) -> XYZ {
        let n = Double(1 << z)
        let lat = max(-85.05112878, min(85.05112878, latDeg)) * .pi / 180
        let x = Int(((lonDeg + 180) / 360 * n).rounded(.down))
        let y = Int(((1 - log(tan(lat) + 1 / cos(lat)) / .pi) / 2 * n).rounded(.down))
        return XYZ(z: z, x: min(max(x, 0), (1 << z) - 1), y: min(max(y, 0), (1 << z) - 1))
    }

    public static func quadkey(_ t: XYZ) -> String {
        var s = ""
        for i in stride(from: t.z, to: 0, by: -1) {
            let m = 1 << (i - 1)
            var d = 0
            if t.x & m != 0 { d += 1 }
            if t.y & m != 0 { d += 2 }
            s += String(d)
        }
        return s
    }

    /// EPSG:3857 外包框 (minX, minY, maxX, maxY)。
    public static func bbox3857(_ t: XYZ) -> (Double, Double, Double, Double) {
        let world = 2 * Double.pi * Mercator.a
        let size = world / Double(1 << t.z)
        let minX = -world / 2 + Double(t.x) * size
        let maxY = world / 2 - Double(t.y) * size
        return (minX, maxY - size, minX + size, maxY)
    }

    /// 把「已 resolve 的 MapLibre 语法 URL」填成可直接请求的地址（供测试按钮使用）。
    public static func fill(_ url: String, _ t: XYZ, tms: Bool = false) -> String {
        let (a, b, c, d) = bbox3857(t)
        let y = tms ? (1 << t.z) - 1 - t.y : t.y
        return url.replacingOccurrences(of: "{z}", with: String(t.z))
            .replacingOccurrences(of: "{x}", with: String(t.x))
            .replacingOccurrences(of: "{y}", with: String(y))
            .replacingOccurrences(of: "{quadkey}", with: quadkey(t))
            .replacingOccurrences(of: "{bbox-epsg-3857}", with: String(format: "%.6f,%.6f,%.6f,%.6f", a, b, c, d))
    }
}
