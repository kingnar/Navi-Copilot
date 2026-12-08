import Foundation

/// S-57 净室物标语义映射、SLCONS 泊位线提取（共线抽稀 ≤ 2.5 m）与前向安全水域预扫描。
/// 严格纯逻辑，不依赖 UIKit。
public enum S57Portrayal {
    /// 常见 S-57 物标英文缩写到中文引航名称的映射。
    public static func chineseName(for acronym: String) -> String {
        switch acronym {
        case "DEPARE": "水深区 (DEPARE)"
        case "DRGARE": "疏浚区 / 航道港池 (DRGARE)"
        case "DEPCNT": "等深线 (DEPCNT)"
        case "SOUNDG": "水深点 (SOUNDG)"
        case "LNDARE": "陆地区 (LNDARE)"
        case "COALNE": "海岸线 (COALNE)"
        case "SLCONS": "岸线建筑 / 码头 (SLCONS)"
        case "BERTHS": "泊位 (BERTHS)"
        case "PONTON": "浮码头 (PONTON)"
        case "MORFAC": "系泊设施 / 系船柱 (MORFAC)"
        case "FAIRWY": "航道 (FAIRWY)"
        case "NAVLNE": "导标线 (NAVLNE)"
        case "RECTRC": "推荐航线 (RECTRC)"
        case "TSSLPT": "分道通航带 (TSSLPT)"
        case "TSSBND": "分道边界 (TSSBND)"
        case "BRIDGE": "桥梁 (BRIDGE)"
        case "CBLOHD": "架空电缆 (CBLOHD)"
        case "ACHARE": "锚地 (ACHARE)"
        case "RESARE": "限制区 / 禁航区 (RESARE)"
        case "CTNARE": "警戒区 (CTNARE)"
        case "LIGHTS": "灯标 / 灯质 (LIGHTS)"
        case "BOYLAT": "侧面浮标 (BOYLAT)"
        case "BOYCAR": "方位浮标 (BOYCAR)"
        case "BOYISD": "孤立危险浮标 (BOYISD)"
        case "BOYSAW": "安全水域浮标 (BOYSAW)"
        case "BOYSPP": "专用浮标 (BOYSPP)"
        case "BCNLAT": "侧面立标 (BCNLAT)"
        case "BCNCAR": "方位立标 (BCNCAR)"
        case "BCNISD": "孤立危险立标 (BCNISD)"
        case "BCNSAW": "安全水域立标 (BCNSAW)"
        case "BCNSPP": "专用立标 (BCNSPP)"
        case "WRECKS": "沉船 (WRECKS)"
        case "UWTROC": "暗礁 / 水下礁石 (UWTROC)"
        case "OBSTRN": "水下障碍物 (OBSTRN)"
        default: acronym
        }
    }

    /// 格式化灯质短标签（如 `Fl(2) 5s`）。
    public static func lightLabel(attrs: [String: S57Attr]) -> String? {
        var parts: [String] = []
        if case .int(let lc)? = attrs["LITCHR"] {
            let txt: String = switch lc {
            case 1: "F"
            case 2: "Fl"
            case 3: "LFl"
            case 4: "Q"
            case 5: "VQ"
            case 7: "Iso"
            case 8: "Oc"
            default: "Lt"
            }
            parts.append(txt)
        }
        if case .string(let grp)? = attrs["SIGGRP"], !grp.isEmpty, grp != "1" {
            parts.append("(\(grp))")
        }
        if case .double(let per)? = attrs["SIGPER"], per > 0 {
            parts.append(String(format: "%.0fs", per))
        } else if case .int(let per)? = attrs["SIGPER"], per > 0 {
            parts.append("\(per)s")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// 从 S-57 `SLCONS` / `BERTHS` 要素提取泊位折线（Douglas–Peucker 抽稀，最大偏差 ≤ 容差，对标 SEAiq `DockHelp`）。
public enum S57BerthExtractor {
    /// 折线抽稀：保证被删除的每个原始点到结果折线的距离 ≤ `toleranceMeters`（默认 2.5 m）。
    /// 旧实现是「只比上一保留点与下一点」的贪心法，缓弯码头的误差会逐点累积（审核 S1-5）。
    public static func simplifyCollinear(_ coords: [Coord], toleranceMeters: Double = 2.5) -> [Coord] {
        guard coords.count > 2 else { return coords }
        let lat0 = coords[0].lat, lon0 = coords[0].lon
        let r = 6_371_000.0, rad = Double.pi / 180, cosLat = cos(lat0 * rad)
        let xy: [(x: Double, y: Double)] = coords.map { ((($0.lon - lon0) * rad * r * cosLat), (($0.lat - lat0) * rad * r)) }

        /// 点到线段的最短距离（线段退化为点时取点距）。
        func segDistance(_ p: (x: Double, y: Double), _ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double {
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            if len2 < 1e-12 { return ((p.x - a.x) * (p.x - a.x) + (p.y - a.y) * (p.y - a.y)).squareRoot() }
            let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
            let qx = a.x + t * dx, qy = a.y + t * dy
            return ((p.x - qx) * (p.x - qx) + (p.y - qy) * (p.y - qy)).squareRoot()
        }

        let last = coords.count - 1
        var keep = [Bool](repeating: false, count: coords.count)
        keep[0] = true; keep[last] = true
        var stack: [(lo: Int, hi: Int)] = [(0, last)]
        while let seg = stack.popLast() {
            guard seg.hi - seg.lo > 1 else { continue }
            var maxD = -1.0, idx = seg.lo
            for i in (seg.lo + 1)..<seg.hi {
                let d = segDistance(xy[i], xy[seg.lo], xy[seg.hi])
                if d > maxD { maxD = d; idx = i }
            }
            if maxD > toleranceMeters {
                keep[idx] = true
                stack.append((seg.lo, idx)); stack.append((idx, seg.hi))
            }
        }
        return zip(coords, keep).filter { $0.1 }.map { $0.0 }
    }
}

/// 前向扫海安全水域预扫描结果。
public struct S57ShallowHit: Sendable, Equatable {
    public var acronym: String
    public var minDepthMeters: Double?
    public var lat: Double
    public var lon: Double
}

public enum S57SafetyScanner {
    /// 检测给定经纬度包围盒 `(minLon, minLat, maxLon, maxLat)` 内是否存在浅于 `safetyDepth` 的 `DEPARE`/`DRGARE` 或水下危险物。
    public static func scan(features: [S57Feature], bbox: (w: Double, s: Double, e: Double, n: Double), safetyDepth: Double) -> [S57ShallowHit] {
        var hits: [S57ShallowHit] = []
        for f in features {
            let isDepthArea = (f.acronym == "DEPARE" || f.acronym == "DRGARE")
            let isHazard = (f.acronym == "WRECKS" || f.acronym == "UWTROC" || f.acronym == "OBSTRN")
            guard isDepthArea || isHazard else { continue }
            if isDepthArea {
                let d1: Double? = {
                    if case .double(let v)? = f.attrs["DRVAL1"] { return v }
                    if case .int(let v)? = f.attrs["DRVAL1"] { return Double(v) }
                    return nil
                }()
                guard (d1 ?? -99) < safetyDepth else { continue }
                if let c = firstCoordInside(f.geometry, bbox: bbox) {
                    hits.append(S57ShallowHit(acronym: f.acronym, minDepthMeters: d1, lat: c.lat, lon: c.lon))
                }
            } else if isHazard {
                let valsou: Double? = {
                    if case .double(let v)? = f.attrs["VALSOU"] { return v }
                    if case .int(let v)? = f.attrs["VALSOU"] { return Double(v) }
                    return nil
                }()
                if let v = valsou, v > safetyDepth { continue }
                if let c = firstCoordInside(f.geometry, bbox: bbox) {
                    hits.append(S57ShallowHit(acronym: f.acronym, minDepthMeters: valsou, lat: c.lat, lon: c.lon))
                }
            }
            if hits.count >= 20 { break }
        }
        return hits
    }

    private static func firstCoordInside(_ g: S57Geometry?, bbox: (w: Double, s: Double, e: Double, n: Double)) -> Coord? {
        func inside(_ c: Coord) -> Bool { c.lon >= bbox.w && c.lon <= bbox.e && c.lat >= bbox.s && c.lat <= bbox.n }
        switch g {
        case .point(let c)?: return inside(c) ? c : nil
        case .lines(let ls)?:
            if let c = ls.flatMap({ $0 }).first(where: inside) { return c }
            for l in ls { if let c = firstCrossing(l, bbox: bbox) { return c } }
            return nil
        case .polygon(let rs)?:
            guard let outer = rs.first, outer.count >= 3 else { return nil }
            if let c = outer.first(where: inside) { return c }
            // 顶点都在框外：边穿越框，或整个框被多边形包住（大浅水面），同样视为命中
            if let c = firstCrossing(outer, bbox: bbox) { return c }
            let center = Coord(lon: (bbox.w + bbox.e) / 2, lat: (bbox.s + bbox.n) / 2)
            if pointInRing(center, outer) { return center }
            return nil
        default: return nil
        }
    }

    private static func pointInRing(_ p: Coord, _ ring: [Coord]) -> Bool {
        var inside = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            let a = ring[i], b = ring[j]
            if (a.lat > p.lat) != (b.lat > p.lat),
               p.lon < (b.lon - a.lon) * (p.lat - a.lat) / (b.lat - a.lat) + a.lon { inside.toggle() }
            j = i
        }
        return inside
    }

    /// 折线任一线段与矩形相交时返回交点附近的一个坐标（Liang–Barsky 裁剪）。
    private static func firstCrossing(_ pts: [Coord], bbox: (w: Double, s: Double, e: Double, n: Double)) -> Coord? {
        guard pts.count >= 2 else { return nil }
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            let dx = b.lon - a.lon, dy = b.lat - a.lat
            var t0 = 0.0, t1 = 1.0
            let p = [-dx, dx, -dy, dy]
            let q = [a.lon - bbox.w, bbox.e - a.lon, a.lat - bbox.s, bbox.n - a.lat]
            var ok = true
            for k in 0..<4 {
                if p[k] == 0 { if q[k] < 0 { ok = false; break } }
                else {
                    let r = q[k] / p[k]
                    if p[k] < 0 { if r > t1 { ok = false; break }; t0 = max(t0, r) }
                    else { if r < t0 { ok = false; break }; t1 = min(t1, r) }
                }
            }
            if ok, t0 <= t1 { return Coord(lon: a.lon + dx * t0, lat: a.lat + dy * t0) }
        }
        return nil
    }
}
