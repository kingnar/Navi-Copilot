import Foundation

/// 图幅数据覆盖范围（M_COVR）：`CATCOV=1` 的面为有数据区，`CATCOV=2` 为无数据区（洞）。
/// 只存必要的环坐标（`[lon0, lat0, lon1, lat1, …]` 扁平数组），可直接写进 App 的图幅索引。
public struct S57Coverage: Codable, Sendable, Equatable {
    /// 一个面：`rings[0]` 为外环，其后为内环。
    public struct Polygon: Codable, Sendable, Equatable {
        public var rings: [[Double]]
        public init(rings: [[Double]]) { self.rings = rings }

        public func contains(lon: Double, lat: Double) -> Bool {
            guard let outer = rings.first, Self.inRing(outer, lon, lat) else { return false }
            return !rings.dropFirst().contains { Self.inRing($0, lon, lat) }
        }

        /// 射线法；坐标为扁平 `[lon, lat, …]`。
        static func inRing(_ r: [Double], _ x: Double, _ y: Double) -> Bool {
            let n = r.count / 2
            guard n >= 3 else { return false }
            var inside = false, j = n - 1
            for i in 0..<n {
                let xi = r[2 * i], yi = r[2 * i + 1], xj = r[2 * j], yj = r[2 * j + 1]
                if (yi > y) != (yj > y), x < (xj - xi) * (y - yi) / (yj - yi) + xi { inside.toggle() }
                j = i
            }
            return inside
        }
    }

    public var covered: [Polygon]
    public var uncovered: [Polygon]
    public init(covered: [Polygon] = [], uncovered: [Polygon] = []) { self.covered = covered; self.uncovered = uncovered }

    /// 从要素里提取 M_COVR。图幅没有 M_COVR（或没有 `CATCOV=1` 的面）时返回 nil，调用方应退回外包框。
    public init?(features: [S57Feature]) {
        var cov: [Polygon] = [], unc: [Polygon] = []
        for f in features where f.acronym == "M_COVR" {
            guard case .polygon(let rings)? = f.geometry, !rings.isEmpty else { continue }
            let poly = Polygon(rings: rings.map { $0.flatMap { [$0.lon, $0.lat] } })
            if case .int(2)? = f.attrs["CATCOV"] { unc.append(poly) } else { cov.append(poly) }
        }
        guard !cov.isEmpty else { return nil }
        self.init(covered: cov, uncovered: unc)
    }

    public func contains(lon: Double, lat: Double) -> Bool {
        covered.contains { $0.contains(lon: lon, lat: lat) } && !uncovered.contains { $0.contains(lon: lon, lat: lat) }
    }
}
