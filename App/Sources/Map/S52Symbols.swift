import UIKit
import S57Kit
@preconcurrency import MapLibre

/// S-52 点符号：图集 + 位置表 + 点要素查找表，均由 `scripts/gen_s52_tables.py --symbols` 从 OpenCPN `chartsymbols.xml` / `rastersymbols-*.png` 生成
/// （GPL，仅个人自用，分发前须替换，见 THIRD_PARTY_NOTICES.md）。三张图集（day / dusk / dark）布局相同，各自带对应调色板。
enum S52Symbols {
    struct Cell: Decodable { let x, y, w, h, px, py: Int }

    /// 点要素查找表；资源缺失时为 nil，App 退回圆点。
    static let lookup: S52PointLookup? = {
        guard let u = Bundle.main.url(forResource: "lookups-s52", withExtension: "json", subdirectory: "S52"),
              let d = try? Data(contentsOf: u) else { return nil }
        return try? S52PointLookup(json: d)
    }()

    static let cells: [String: Cell] = {
        guard let u = Bundle.main.url(forResource: "symbols", withExtension: "json", subdirectory: "S52"),
              let d = try? Data(contentsOf: u), let m = try? JSONDecoder().decode([String: Cell].self, from: d) else { return [:] }
        return m
    }()

    private static func sheet(_ theme: ThemeMode) -> CGImage? {
        let n: String
        switch theme { case .day: n = "rastersymbols-day"; case .dusk: n = "rastersymbols-dusk"; case .night: n = "rastersymbols-dark" }
        guard let u = Bundle.main.url(forResource: n, withExtension: "png", subdirectory: "S52"),
              let img = UIImage(contentsOfFile: u.path) else { return nil }
        return img.cgImage
    }

    /// 图标显示倍率：图集按约 0.32 mm 像素制作，Retina 屏上取 2× 以接近 NOAA 在线图的相对大小。
    static let imageScale: CGFloat = 1.5

    /// 裁出一枚符号，并把画布补成「枢轴点在正中」，这样 MapLibre 默认的居中锚点就是 S-52 的枢轴点。
    static func images(for theme: ThemeMode) -> [String: UIImage] {
        guard let sheet = sheet(theme) else { return [:] }
        var out: [String: UIImage] = [:]
        out.reserveCapacity(cells.count)
        for (name, c) in cells {
            guard c.w > 0, c.h > 0, let crop = sheet.cropping(to: CGRect(x: c.x, y: c.y, width: c.w, height: c.h)) else { continue }
            let hw = max(c.px, c.w - c.px), hh = max(c.py, c.h - c.py)
            let size = CGSize(width: 2 * hw, height: 2 * hh)
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = imageScale; fmt.opaque = false; fmt.preferredRange = .standard
            let img = UIGraphicsImageRenderer(size: CGSize(width: size.width / imageScale, height: size.height / imageScale), format: fmt).image { _ in
                UIImage(cgImage: crop, scale: imageScale, orientation: .up)
                    .draw(at: CGPoint(x: CGFloat(hw - c.px) / imageScale, y: CGFloat(hh - c.py) / imageScale))
            }
            // 个别符号的枢轴超出位图（如 ARPSIX01）会渲染出 0×0 图，MapLibre 的 setImage 遇到会直接抛 C++ 异常
            guard img.size.width > 0, img.size.height > 0, img.cgImage != nil else { continue }
            out[name] = img
        }
        return out
    }

    /// 点要素的符号名与旋转角（写进 GeoJSON 的 `sym` / `symRot`）。查不到符号时返回空，调用方保留圆点兜底。
    /// 水下危险物（`CS(OBSTRN04 / WRECKS02)`）另写 `dv`（比较深度）、`iso`（孤立危险物候选）与 `hostD1`（所在水深面最大 DRVAL1），
    /// 最后与安全等深线的比较由图层谓词在渲染时完成（安全等深线可随时调整）。
    static func properties(for f: S57Feature, depthAreas: [S57Hazard.DepthArea]) -> [String: Any] {
        guard let lookup, let m = lookup.match(acronym: f.acronym, attrs: f.attrs) else { return [:] }
        var x: [String: Any] = ["dc": categoryCode(m.displayCategory)]
        // 要素文字（名称等）：只写进有符号或有条件符号的点要素
        if let t = m.renderTexts(f.attrs) { x["lbl"] = t; if let g = m.text?.group { x["tg"] = g } }
        // 水下危险物的水深值（SNDFRM02）：有 VALSOU 的障碍物 / 礁石 / 沉船
        if ["OBSTRN", "UWTROC", "WRECKS"].contains(f.acronym), let v = S57Hazard.double(f.attrs["VALSOU"]) { x["vlbl"] = S57GeoJSON.soundingLabel(v) }
        if m.csp == "LIGHTS06" || m.csp == "LIGHTS05" {   // OpenCPN 的 LIGHTS05 直接转调 LIGHTS06
            let r = S57Light.evaluate(attrs: f.attrs)
            if let sec = r.sector {
                x["sym"] = sectorName(sec); x["symRot"] = sec.startBearing
            } else if let s = r.symbol, cells[s] != nil {
                x["sym"] = s
                if let d = r.rotation { x["symRot"] = d }
            }
            return x
        }
        if let csp = m.csp, let r = S57Hazard.evaluate(acronym: f.acronym, csp: csp, attrs: f.attrs) {
            if let s = r.symbol, cells[s] != nil { x["sym"] = s }
            if let s = r.shallowSymbol, cells[s] != nil { x["symS"] = s }
            if let dv = r.depthValue { x["dv"] = dv }
            if let q = S57Quality.pointSymbol(attrs: f.attrs), cells[q] != nil { x["qsym"] = q }   // QUAPNT01
            if r.isolatedCandidate, case .point(let c)? = f.geometry, let h = S57Hazard.hostDepth(at: c, in: depthAreas) {
                x["iso"] = 1; x["hostD1"] = h
            }
            return x
        }
        guard let s = m.symbol, cells[s] != nil else { return [:] }
        x["sym"] = s
        if let d = m.rotationDeg { x["symRot"] = d }
        else if let a = m.rotationAttr {
            switch f.attrs[a] { case .double(let d)?: x["symRot"] = d; case .int(let i)?: x["symRot"] = Double(i); default: break }
        }
        return x
    }

    // MARK: 水深点（SNDFRM04：小数下沉），图名 `SND|A或B|整数|小数`

    static func isSounding(_ name: String) -> Bool { name.hasPrefix("SND|") }

    static func soundingImage(named name: String, theme: ThemeMode) -> UIImage? {
        let p = name.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 4 else { return nil }
        let color = S52Palette.color(p[1] == "A" ? "SNDG2" : "SNDG1", theme)
        let halo = S52Palette.color("DEPDW", theme).withAlphaComponent(0.9)
        let big = UIFont.systemFont(ofSize: 11, weight: .medium), small = UIFont.systemFont(ofSize: 8, weight: .medium)
        let w = (p[2] as NSString).size(withAttributes: [.font: big]), f = (p[3] as NSString).size(withAttributes: [.font: small])
        let pad: CGFloat = 2, drop: CGFloat = 3
        let size = CGSize(width: ceil(w.width + f.width) + 2 * pad, height: ceil(w.height + drop) + 2 * pad)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 3; fmt.opaque = false; fmt.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            func draw(_ dx: CGFloat, _ dy: CGFloat, _ c: UIColor) {
                (p[2] as NSString).draw(at: CGPoint(x: pad + dx, y: pad + dy), withAttributes: [.font: big, .foregroundColor: c])
                // 小数与整数共用基线再下沉 drop：小字顶部对齐 = 大字顶部 + (大字高 − 小字高) + drop
                (p[3] as NSString).draw(at: CGPoint(x: pad + w.width + dx, y: pad + (w.height - f.height) + drop + dy), withAttributes: [.font: small, .foregroundColor: c])
            }
            for (dx, dy) in [(-1.0, 0.0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)] { draw(CGFloat(dx), CGFloat(dy), halo) }
            draw(0, 0, color)
        }
    }

    // MARK: 扇形灯弧（按名字即时绘制，MapLibre 找不到图时回调 `didFailToLoadImage`）

    /// 图名形如 `SEC|LITRD|90|10|0`（颜色、张角、弧半径 mm、是否模糊）；弧从正北顺时针画起，图标旋转角 = 起点方位。
    static func sectorName(_ s: S57Light.Sector) -> String {
        "SEC|\(s.colour.rawValue)|\(Int(s.sweep.rounded()))|\(Int(s.arcRadiusMM))|\(s.faint ? 1 : 0)"
    }
    static func isSector(_ name: String) -> Bool { name.hasPrefix("SEC|") }

    /// 图集按约 0.32 mm 像素制作，1 mm ≈ 3.1 个符号像素。
    private static let pxPerMM = 3.125

    static func sectorImage(named name: String, theme: ThemeMode) -> UIImage? {
        let p = name.split(separator: "|").map(String.init)
        guard p.count == 5, let sweep = Double(p[2]), let mm = Double(p[3]) else { return nil }
        let faint = p[4] == "1"
        let arcR = mm * pxPerMM, legR = 25 * pxPerMM
        let half = legR + 4, k = imageScale
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = k; fmt.opaque = false; fmt.preferredRange = .standard
        let side = 2 * half / k
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: fmt).image { ctx in
            let c = CGPoint(x: side / 2, y: side / 2)
            let a0 = -CGFloat.pi / 2, a1 = a0 + CGFloat(sweep) * .pi / 180
            func arc(_ color: UIColor, _ w: CGFloat) {
                let path = UIBezierPath(arcCenter: c, radius: arcR / k, startAngle: a0, endAngle: a1, clockwise: true)
                path.lineWidth = w / k; color.setStroke(); path.stroke()
            }
            func leg(_ a: CGFloat, _ color: UIColor) {
                let path = UIBezierPath(); path.move(to: c)
                path.addLine(to: CGPoint(x: c.x + cos(a) * legR / k, y: c.y + sin(a) * legR / k))
                path.lineWidth = 1 / k; path.setLineDash([4 / k, 3 / k], count: 2, phase: 0); color.setStroke(); path.stroke()
            }
            let col = S52Palette.color(faint ? "CHBLK" : p[1], theme)
            if faint { arc(S52Palette.color("CHBRN", theme), 1) }
            else { arc(S52Palette.color("OUTLW", theme), 4); arc(col, 2) }
            leg(a0, col); leg(a1, col)
        }
    }

    // MARK: 线 / 面（P4a：只取 `AC` 填充与 `LS` 线型；`AP` / `LC` / `CS` 另议）

    /// 已由手写图层负责的物标，不走通用线 / 面图层（避免重复绘制）。
    static let handwritten: Set<String> = ["DEPARE", "DRGARE", "LNDARE", "DEPCNT", "COALNE", "SLCONS", "BERTHS", "PONTON", "MORFAC",
                                           "BRIDGE", "CBLOHD",
                                           "M_COVR", "M_QUAL", "M_NSYS", "M_ACCY"]

    /// 查找表的显示类别 → 0 基本 / 1 标准 / 2 其他（用于 `dc` 属性与图层门控）。
    static func categoryCode(_ c: String) -> Int { c == "Displaybase" ? 0 : (c == "Standard" ? 1 : 2) }

    /// 手写图层物标的显示类别：只取查找表的类别，不取其符号 / 线型（这些由手写图层负责）。
    static func handwrittenCategory(for f: S57Feature) -> Int? {
        guard let lookup else { return nil }
        for t in [S52PointLookup.Table.lines, .symbolized, .plain, .paper, .simplified] {
            if let m = lookup.match(acronym: f.acronym, attrs: f.attrs, table: t) { return categoryCode(m.displayCategory) }
        }
        return nil
    }

    static func shapeProperties(for f: S57Feature) -> [String: Any] {
        if handwritten.contains(f.acronym) { return handwrittenCategory(for: f).map { ["dc": $0] } ?? [:] }
        guard let lookup else { return [:] }
        let table: S52PointLookup.Table
        switch f.geometry { case .lines?: table = .lines; case .polygon?: table = .symbolized; default: return [:] }
        guard let m = lookup.match(acronym: f.acronym, attrs: f.attrs, table: table) else { return [:] }
        var x: [String: Any] = ["dc": categoryCode(m.displayCategory)]
        // 线要素上的文字（TE / TX，如航向线的「045 deg」）：沿线放置
        if table == .lines, let t = m.renderTexts(f.attrs) { x["lbl"] = t; if let g = m.text?.group { x["tg"] = g } }
        // 线要素的中点符号（RDOCAL02 / SNDWAV02 / WATTUR02 …）；有旋转属性（如 ORIENT）时带上
        func rot(_ s: S52PointLookup.SymbolRef) -> Double? {
            if let d = s.rotationDeg { return d }
            guard let a = s.rotationAttr else { return nil }
            switch f.attrs[a] { case .double(let d)?: return d; case .int(let i)?: return Double(i); default: return nil }
        }
        if table == .lines {
            for (i, s) in m.symbols.filter({ cells[$0.name] != nil }).prefix(2).enumerated() {
                let k = i == 0 ? "asym" : "asym2"
                x[k] = s.name
                if let d = rot(s) { x[k + "Rot"] = d }
            }
        }
        if table == .symbolized, let c = m.areaColour { x["ac"] = c }
        if let l = m.line { x["lsP"] = l.pattern.rawValue; x["lsW"] = l.width; x["lsC"] = l.colour }
        if table == .symbolized, let a = m.pattern, S52HpglImages.has(pattern: a) { x["ap"] = "AP|" + a }
        // 面中心符号：SY(..) 直接取；RESARE02 由限制区过程选
        if table == .symbolized {
            if m.csp == "RESARE02" { x["asym"] = S57Restrict.resare02(f.attrs).symbol }
            else {
                for (i, s) in m.symbols.filter({ cells[$0.name] != nil }).prefix(2).enumerated() {
                    let k = i == 0 ? "asym" : "asym2"
                    x[k] = s.name
                    if let d = rot(s) { x[k + "Rot"] = d }
                }
            }
            if m.csp == "RESTRN01", let r = S57Restrict.restrn01(f.attrs) { x[x["asym"] == nil ? "asym" : "asym2"] = r }
        }
        let lcName = m.complexLine
        // RESARE02 默认按「平边界」LS(DASH,2,CHMGD) 绘制（S-52 ECDIS 默认；符号化边界 `S57Restrict.boundary` 留作开关）。
        if m.csp == "RESARE02" { x["lsP"] = "DASH"; x["lsW"] = 2; x["lsC"] = "CHMGD" }
        if let c = lcName, S52HpglImages.has(line: c) {
            x["lc"] = "LC|" + c
            x["lcW"] = (S52HpglImages.lineHeight(c) ?? 8).rounded(.up) + 1
        }
        return x
    }

    /// 色名 → 颜色的 MapLibre 匹配表达式（键为要素属性 `key`）。
    static func colourMatch(key: String, theme: ThemeMode, fallback: UIColor) -> NSExpression {
        var dict: [NSExpression: NSExpression] = [:]
        for (t, _) in S52Palette.rgb(theme) { dict[NSExpression(forConstantValue: t)] = NSExpression(forConstantValue: S52Palette.color(t, theme)) }
        return NSExpression(forMLNMatchingKey: NSExpression(forKeyPath: key), in: dict, default: NSExpression(forConstantValue: fallback))
    }
}
