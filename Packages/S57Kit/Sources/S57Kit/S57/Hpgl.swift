import Foundation

/// S-52 符号 / 图案 / 复合线型里用的 HPGL 子集的解析（只解析，不绘制；绘制在 App 里用 CoreGraphics）。
/// 坐标单位 0.01 mm，y 向下（与 S-52 符号坐标一致）。支持：`SP<笔号>` 选笔、`SW<n>` 笔宽、`ST<n>` 透明度（忽略）、
/// `PU` / `PD` 抬笔 / 落笔、`PM0 … PM2` + `FP` 多边形填充、`EP` 多边形描边、`CI<r>` 圆。
public enum S52Hpgl {
    public enum Command: Equatable, Sendable {
        case pen(Character)
        case width(Double)
        case move(x: Double, y: Double)                 // PU：移到最后一个点
        case line([(x: Double, y: Double)])             // PD：从当前点依次连线
        case beginPolygon, endPolygon, fillPolygon, edgePolygon
        case circle(Double)

        public static func == (a: Command, b: Command) -> Bool {
            switch (a, b) {
            case (.pen(let x), .pen(let y)): return x == y
            case (.width(let x), .width(let y)): return x == y
            case (.move(let x1, let y1), .move(let x2, let y2)): return x1 == x2 && y1 == y2
            case (.line(let p), .line(let q)): return p.count == q.count && zip(p, q).allSatisfy { $0.x == $1.x && $0.y == $1.y }
            case (.beginPolygon, .beginPolygon), (.endPolygon, .endPolygon), (.fillPolygon, .fillPolygon), (.edgePolygon, .edgePolygon): return true
            case (.circle(let x), .circle(let y)): return x == y
            default: return false
            }
        }
    }

    static func points(_ s: Substring) -> [(x: Double, y: Double)] {
        let v = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return stride(from: 0, to: v.count - 1, by: 2).map { (x: v[$0], y: v[$0 + 1]) }
    }

    public static func parse(_ text: String) -> [Command] {
        var out: [Command] = []
        for raw in text.split(separator: ";") {
            let c = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard c.count >= 2 else { continue }
            let op = String(c.prefix(2)), rest = c.dropFirst(2)
            switch op {
            case "SP": if let ch = rest.first { out.append(.pen(ch)) }
            case "SW": if let w = Double(rest) { out.append(.width(w)) }
            case "PU": if let p = points(rest).last { out.append(.move(x: p.x, y: p.y)) }
            case "PD": let p = points(rest); if !p.isEmpty { out.append(.line(p)) }
            case "PM": out.append(rest.trimmingCharacters(in: .whitespaces) == "2" ? .endPolygon : .beginPolygon)
            case "FP": out.append(.fillPolygon)
            case "EP": out.append(.edgePolygon)
            case "CI": if let r = Double(rest.split(separator: ",").first ?? "") { out.append(.circle(r)) }
            default: break   // ST 等忽略
            }
        }
        return out
    }

    /// 色名引用串（`<笔号><5 字符色名>` 重复）→ 笔号到色名。
    public static func penColours(_ ref: String) -> [Character: String] {
        var m: [Character: String] = [:]
        let cs = Array(ref)
        var i = 0
        while i + 6 <= cs.count { m[cs[i]] = String(cs[(i + 1)..<(i + 6)]); i += 6 }
        return m
    }
}
