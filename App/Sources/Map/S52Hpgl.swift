import UIKit
import S57Kit

/// 面图案（AP）与复合线型（LC）：按 `hpgl.json` 的矢量定义，用当前主题的调色板栅格化。
/// 图名 `AP|名` / `LC|名`，MapLibre 找不到时经 `didFailToLoadImage` 即时生成；数据来源同 S52Symbols（OpenCPN，GPL，仅个人自用）。
enum S52HpglImages {
    struct Def: Decodable { let h: String; let w, ht, ox, oy, px, py, dmin: Int; let stag: Bool; let col: String }
    private struct Table: Decodable { let patterns: [String: Def]; let lines: [String: Def] }

    private static let table: Table? = {
        guard let u = Bundle.main.url(forResource: "hpgl", withExtension: "json", subdirectory: "S52"),
              let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(Table.self, from: d)
    }()

    /// 矢量图案（运行时栅格化）。
    static func hasVector(pattern n: String) -> Bool { table?.patterns[n] != nil }
    /// 有矢量图案，或图集里有同名位图图案（`AP|名`，随主题图集裁出）。
    static func has(pattern n: String) -> Bool { hasVector(pattern: n) || S52Symbols.cells["AP|" + n] != nil }
    static func has(line n: String) -> Bool { table?.lines[n] != nil }
    /// 复合线型图的逻辑高度（pt）：MapLibre 的 line-pattern 只显示线宽范围内的部分，线宽必须不小于它。
    static func lineHeight(_ n: String) -> Double? {
        guard let d = table?.lines[n] else { return nil }
        let half = Double(max(d.py - d.oy, d.oy + d.ht - d.py, 1))
        return 2 * half / unitsPerPx / S52Symbols.SizePreset.compact.imageScale   // 以紧凑档为基准存进缓存；实际线宽 = 此值 × `S52Symbols.lineFactor`
    }
    /// 只有矢量图案 / 线型才由 `didFailToLoadImage` 即时生成；位图图案在 `S52Symbols.images` 里已预先登记。
    static func isHpgl(_ name: String) -> Bool { (name.hasPrefix("AP|") && hasVector(pattern: String(name.dropFirst(3)))) || name.hasPrefix("LC|") }

    /// 1 个符号像素 = 0.32 mm = 32 个 HPGL 单位。
    private static let unitsPerPx = 32.0

    static func image(named name: String, theme: ThemeMode) -> UIImage? {
        guard let table else { return nil }
        let isPattern = name.hasPrefix("AP|"), key = String(name.dropFirst(3))
        guard let def = (isPattern ? table.patterns : table.lines)[key] else { return nil }
        let k = S52Symbols.imageScale
        let colours = S52Hpgl.penColours(def.col)
        let cmds = S52Hpgl.parse(def.h)
        let u = unitsPerPx

        // 画布（符号像素）：图案 = 符号盒 + 最小间距（错排则两行、第二行偏半格）；线型 = 一个周期宽、枢轴在竖直正中
        let cellW = max(Double(def.w), 1), cellH = max(Double(def.ht), 1)
        var W: Double, H: Double
        var shifts: [(Double, Double)]       // 符号盒左上角在画布里的位置（HPGL 单位，相对盒子）
        var dy = 0.0
        if isPattern {
            let gx = Double(def.dmin), gy = Double(def.dmin)
            W = cellW + gx; H = (cellH + gy) * (def.stag ? 2 : 1)
            shifts = def.stag ? [(0, 0), (W / 2, cellH + gy), (-W / 2, cellH + gy)] : [(0, 0)]
        } else {
            let up = Double(def.py - def.oy), down = Double(def.oy + def.ht - def.py)
            let half = max(up, down, 1)
            W = cellW; H = 2 * half; dy = half - up
            shifts = [(0, 0)]
        }
        let size = CGSize(width: W / u / k, height: H / u / k)
        guard size.width >= 1 / k, size.height >= 1 / k else { return nil }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = k; fmt.opaque = false; fmt.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let g = ctx.cgContext
            for (sx, sy) in shifts {
                g.saveGState()
                // 点位 (x, y)（HPGL）→ 画布点：((x − ox + sx) / u / k, (y − oy + sy + dy) / u / k)
                func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: (x - Double(def.ox) + sx) / u / k, y: (y - Double(def.oy) + sy + dy) / u / k) }
                var colour = UIColor.black
                var width = 1.0
                var cur = (x: 0.0, y: 0.0)
                var poly: UIBezierPath?
                for c in cmds {
                    switch c {
                    case .pen(let p): colour = S52Palette.color(colours[p] ?? "CHBLK", theme)
                    case .width(let w): width = w
                    case .move(let x, let y): cur = (x, y); poly?.move(to: pt(x, y))
                    case .line(let ps):
                        let path = poly ?? UIBezierPath()
                        if poly == nil { path.move(to: pt(cur.x, cur.y)) }
                        for p in ps { path.addLine(to: pt(p.x, p.y)); cur = (p.x, p.y) }
                        if poly == nil { path.lineWidth = max(width / k, 0.5); path.lineCapStyle = .round; colour.setStroke(); path.stroke() }
                    case .beginPolygon: poly = UIBezierPath(); poly?.move(to: pt(cur.x, cur.y))
                    case .endPolygon: break
                    case .fillPolygon: if let p = poly { p.close(); colour.setFill(); p.fill() }; poly = nil
                    case .edgePolygon: if let p = poly { p.close(); p.lineWidth = max(width / k, 0.5); colour.setStroke(); p.stroke() }; poly = nil
                    case .circle(let r):
                        let c = pt(cur.x, cur.y), rr = r / u / k
                        let path = UIBezierPath(arcCenter: c, radius: rr, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
                        path.lineWidth = max(width / k, 0.5); colour.setStroke(); path.stroke()
                    }
                }
                g.restoreGState()
            }
        }
    }
}
