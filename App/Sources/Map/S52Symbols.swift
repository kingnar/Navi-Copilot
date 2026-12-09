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

    /// 符号 / 线宽尺寸档（B5）。S-52 的 1 个符号像素 = 0.32 mm；iOS 1 pt ≈ 1/160 英寸（近似值，未按机型取【待核实】），
    /// 故物理尺寸下 1 像素 ≈ 0.32 × 160 / 25.4 ≈ 2.0 pt。`紧凑` 是此前目测定的 0.67 pt / 像素（手机屏上更合适）。
    enum SizePreset: Int, CaseIterable {
        case compact = 0, medium = 1, physical = 2
        /// 每个 pt 含多少符号像素（UIImage.scale）
        var imageScale: CGFloat { switch self { case .compact: 1.5; case .medium: 1.0; case .physical: CGFloat(1 / (0.32 * 160 / 25.4)) } }
        var title: String { switch self { case .compact: "紧凑"; case .medium: "适中"; case .physical: "S-52 实物尺寸" } }
    }
    nonisolated(unsafe) static var sizePreset: SizePreset = {
        let v = UserDefaults.standard.object(forKey: "s52SizePreset") == nil ? 0 : UserDefaults.standard.integer(forKey: "s52SizePreset")
        return SizePreset(rawValue: v) ?? .compact
    }()
    /// 图标显示倍率：图集按约 0.32 mm 像素制作；紧凑档在 Retina 屏上取 1.5 以接近 NOAA 在线图的相对大小。
    static var imageScale: CGFloat { sizePreset.imageScale }
    /// 手写线宽 / 常量线宽的放大系数（相对紧凑档）：线宽以符号像素计，与图标同比。
    /// 文字大小系数：不做 mm 换算（S-52 文字高度按字体不同，手机屏上直接取物理尺寸会过大），三档取 1 / 1.2 / 1.5 倍。
    static var textFactor: Double { [SizePreset.compact: 1.0, .medium: 1.2, .physical: 1.5][sizePreset] ?? 1 }
    static var lineFactor: Double { Double(SizePreset.compact.imageScale / sizePreset.imageScale) }

    /// 裁出一枚符号，并把画布补成「枢轴点在正中」，这样 MapLibre 默认的居中锚点就是 S-52 的枢轴点。
    static func images(for theme: ThemeMode) -> [String: UIImage] {
        guard let sheet = sheet(theme) else { return [:] }
        var out: [String: UIImage] = [:]
        out.reserveCapacity(cells.count)
        for (name, c) in cells {
            // 位图面图案：整块平铺，不补枢轴边；有同名矢量图案时让位给矢量
            if name.hasPrefix("AP|") {
                guard !S52HpglImages.hasVector(pattern: String(name.dropFirst(3))), c.w > 0, c.h > 0,
                      let crop = sheet.cropping(to: CGRect(x: c.x, y: c.y, width: c.w, height: c.h)) else { continue }
                out[name] = UIImage(cgImage: crop, scale: imageScale, orientation: .up)
                continue
            }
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
    static func properties(for f: S57Feature, depthAreas: [S57Hazard.DepthArea], floatingAtons: Set<String> = []) -> [String: Any] {
        guard let lookup, let m = lookup.match(acronym: f.acronym, attrs: f.attrs) else { return [:] }
        var x: [String: Any] = ["dc": categoryCode(m.displayCategory)]
        // 要素文字（名称等）：只写进有符号或有条件符号的点要素
        if let t = seabedOr(m.renderTexts(f.attrs), f, m) { x["lbl"] = t; textProps(m, &x) }
        // 水下危险物的水深值（SNDFRM02）：有 VALSOU 的障碍物 / 礁石 / 沉船
        if ["OBSTRN", "UWTROC", "WRECKS"].contains(f.acronym), let v = S57Hazard.double(f.attrs["VALSOU"]) { x["vlbl"] = S57GeoJSON.soundingLabel(v) }
        if m.csp == "TOPMAR01" {   // 顶标：随宿主是否浮动选符号
            var fl = false
            if case .point(let c)? = f.geometry { fl = floatingAtons.contains(S57Topmark.key(c)) }
            let s = S57Topmark.symbol(topshp: S57Hazard.int(f.attrs["TOPSHP"]), floating: fl)
            if cells[s] != nil { x["sym"] = s }
            return x
        }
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
        // 新物标（NEWOBJ）的符号图集里没有：按未知物标画问号，不静默丢掉
        let sName = (f.acronym == "NEWOBJ" && m.symbol.map({ cells[$0] == nil }) == true) ? "QUESMRK1" : m.symbol
        guard let s = sName, cells[s] != nil else { return x["lbl"] != nil ? x : [:] }   // 只有文字规则（如 SBDARE 底质）时保留文字
        x["sym"] = s
        // 简化点符号表（航海员选项）：与纸海图符号不同时另存，由图层按设置二选一
        if let sm = lookup.match(acronym: f.acronym, attrs: f.attrs, table: .simplified), let ss = sm.symbol, ss != s, cells[ss] != nil { x["symSimp"] = ss }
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
        guard p.count == 4 || p.count == 5 else { return nil }
        let flags = p.count == 5 ? p[4] : ""
        let swept = flags.contains("s"), lowAcc = flags.contains("q"), drying = flags.contains("u")
        let color = S52Palette.color(p[1] == "A" ? "SNDG2" : "SNDG1", theme)
        let halo = S52Palette.color("DEPDW", theme).withAlphaComponent(0.9)
        let tf = CGFloat(textFactor)
        let big = UIFont.systemFont(ofSize: 11 * tf, weight: .medium), small = UIFont.systemFont(ofSize: 8 * tf, weight: .medium)
        let w = (p[2] as NSString).size(withAttributes: [.font: big]), f = (p[3] as NSString).size(withAttributes: [.font: small])
        let pad: CGFloat = lowAcc ? 5 : 2, drop: CGFloat = 3
        let topExtra: CGFloat = swept ? 4 : 0, botExtra: CGFloat = drying ? 3 : 0
        let textW = ceil(w.width + f.width), textH = ceil(w.height + drop)
        let size = CGSize(width: textW + 2 * pad, height: textH + 2 * pad + topExtra + botExtra)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 3; fmt.opaque = false; fmt.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            let y0 = pad + topExtra   // 文字顶
            func draw(_ dx: CGFloat, _ dy: CGFloat, _ c: UIColor) {
                (p[2] as NSString).draw(at: CGPoint(x: pad + dx, y: y0 + dy), withAttributes: [.font: big, .foregroundColor: c])
                // 小数与整数共用基线再下沉 drop：小字顶部对齐 = 大字顶部 + (大字高 − 小字高) + drop
                (p[3] as NSString).draw(at: CGPoint(x: pad + w.width + dx, y: y0 + (w.height - f.height) + drop + dy), withAttributes: [.font: small, .foregroundColor: c])
            }
            for (dx, dy) in [(-1.0, 0.0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)] { draw(CGFloat(dx), CGFloat(dy), halo) }
            draw(0, 0, color)
            // SNDFRM02 的附加符号（SOUNDx B1 / C2 / A1 的画法按其含义示意：扫测括线、低可靠度虚圈、干出下划线）【具体形状待核实】
            color.setStroke()
            if swept {   // 数字上方一条横线，两端向下的短竖
                let b = UIBezierPath(); let l = pad - 1, r = pad + textW + 1, y = y0 - 2
                b.move(to: CGPoint(x: l, y: y + 2)); b.addLine(to: CGPoint(x: l, y: y)); b.addLine(to: CGPoint(x: r, y: y)); b.addLine(to: CGPoint(x: r, y: y + 2))
                b.lineWidth = 1; b.stroke()
            }
            if drying {   // 数字下方一条横线（代替负号）
                let b = UIBezierPath(); let y = y0 + textH + 1
                b.move(to: CGPoint(x: pad, y: y)); b.addLine(to: CGPoint(x: pad + textW, y: y)); b.lineWidth = 1; b.stroke()
            }
            if lowAcc {   // 包住数字的虚线圆
                let rect = CGRect(x: 1, y: y0 - 4, width: textW + 2 * pad - 2, height: textH + 8)
                let b = UIBezierPath(ovalIn: rect); b.lineWidth = 0.8; b.setLineDash([2, 2], count: 2, phase: 0); b.stroke()
            }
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

    /// SBDARE 的 `TX(NATSUR…)`：NATSUR 是列表属性，通用渲染取不到，改用底质缩写。
    static func seabedOr(_ generic: String?, _ f: S57Feature, _ m: S52PointLookup.Match) -> String? {
        if let generic { return generic }
        if f.acronym == "SBDARE", m.texts.contains(where: { $0.attribute == "NATSUR" }) { return S57Seabed.label(f.attrs) }
        return nil
    }

    /// 文字的版式 / 颜色 / 文字组（取第一条文字规则）：`tj` = `h|v|x|y`，`tc` = 色名，`tg` = 文字组。
    static func textProps(_ m: S52PointLookup.Match, _ x: inout [String: Any]) {
        guard let t = m.text else { return }
        if let g = t.group { x["tg"] = g }
        x["tj"] = t.layoutKey
        if let c = t.colour { x["tc"] = c }
    }

    /// 文字锚点 / 偏移的匹配表达式（键 `tj`）：枚举查找表里出现过的版式。
    /// 锚点：hjust 1 居中 / 2 右 / 3 左（枢轴在文字哪一侧），vjust 1 底 / 2 中 / 3 顶；偏移 x 按 0.55 em / 字宽、y 按 1 em / 字高，y 正为下。
    static let textLayout = textLayoutExpressions()   // 与主题无关，只算一次
    private static func textLayoutExpressions() -> (anchor: NSExpression, offset: NSExpression) {
        var anchors: [NSExpression: NSExpression] = [:], offsets: [NSExpression: NSExpression] = [:]
        for k in lookup?.allTextLayouts ?? [] {
            let p = k.split(separator: "|").compactMap { Int($0) }
            guard p.count == 4 else { continue }
            let h = [1: "", 2: "right", 3: "left"][p[0]] ?? "left", v = [1: "bottom", 2: "", 3: "top"][p[1]] ?? "bottom"
            let name = v.isEmpty && h.isEmpty ? "center" : (v.isEmpty ? h : (h.isEmpty ? v : "\(v)-\(h)"))
            anchors[NSExpression(forConstantValue: k)] = NSExpression(forConstantValue: name)
            offsets[NSExpression(forConstantValue: k)] = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: Double(p[2]) * 0.55, dy: Double(p[3]))))
        }
        let key = NSExpression(forKeyPath: "tj")
        return (NSExpression(forMLNMatchingKey: key, in: anchors, default: NSExpression(forConstantValue: "left")),
                NSExpression(forMLNMatchingKey: key, in: offsets, default: NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 1.1, dy: 0)))))
    }

    /// 手写图层物标的显示类别：只取查找表的类别，不取其符号 / 线型（这些由手写图层负责）。
    static func handwrittenCategory(for f: S57Feature) -> Int? {
        guard let lookup else { return nil }
        for t in [S52PointLookup.Table.lines, .symbolized, .plain, .paper, .simplified] {
            if let m = lookup.match(acronym: f.acronym, attrs: f.attrs, table: t) { return categoryCode(m.displayCategory) }
        }
        return nil
    }

    static func shapeProperties(for f: S57Feature, depthAreas: [S57Hazard.DepthArea] = []) -> [String: Any] {
        if f.acronym == "M_QUAL", case .polygon? = f.geometry, let lookup,   // 数据质量区（CATZOC）：图案由「数据质量」开关控制，不走通用图案层
           let m = lookup.match(acronym: "M_QUAL", attrs: f.attrs, table: .symbolized) {
            var x: [String: Any] = ["dc": categoryCode(m.displayCategory)]
            if let a = m.pattern, S52HpglImages.has(pattern: a) { x["zap"] = "AP|" + a }
            return x
        }
        if handwritten.contains(f.acronym) { return handwrittenCategory(for: f).map { ["dc": $0] } ?? [:] }
        guard let lookup else { return [:] }
        let table: S52PointLookup.Table
        switch f.geometry { case .lines?: table = .lines; case .polygon?: table = .symbolized; default: return [:] }
        guard let m = lookup.match(acronym: f.acronym, attrs: f.attrs, table: table) else { return [:] }
        var x: [String: Any] = ["dc": categoryCode(m.displayCategory)]
        // 线要素上的文字（TE / TX，如航向线的「045 deg」）：沿线放置
        if let t = seabedOr(m.renderTexts(f.attrs), f, m) { x["lbl"] = t; textProps(m, &x) }   // 线：沿线放；面：面内部点放（GeoJSON 另出文字点）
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
        // 平直边界（航海员选项）：面按「平」表取填充色与边线，不用图案 / 复合线型；与符号化表不同的另存 pAc / pLsP / pLsW / pLsC
        if table == .symbolized {
            if let pm = lookup.match(acronym: f.acronym, attrs: f.attrs, table: .plain), pm.csp == nil || pm.csp != m.csp {
                if let c = pm.areaColour { x["pAc"] = c }
                if let l = pm.line { x["pLsP"] = l.pattern.rawValue; x["pLsW"] = l.width; x["pLsC"] = l.colour } else { x["pLsP"] = "NONE"; x["pLsW"] = 0; x["pLsC"] = "CHBLK" }
            } else {   // 平表与符号化表用同一过程（RESARE02、OBSTRN04 …）：边线 / 填充同符号化表，复合线型降为实线
                if let c = x["ac"] { x["pAc"] = c }
                if let p = x["lsP"] { x["pLsP"] = p; x["pLsW"] = x["lsW"] ?? 1; x["pLsC"] = x["lsC"] ?? "CHBLK" }
                else if x["lc"] != nil { x["pLsP"] = "SOLD"; x["pLsW"] = 1; x["pLsC"] = "CHMGD" }
                else { x["pLsP"] = "NONE"; x["pLsW"] = 0; x["pLsC"] = "CHBLK" }
            }
        }
        // OBSTRN04 / WRECKS02 的线、面分支：覆盖上面按查找表静态取的线型 / 填充
        if let csp = m.csp, let r = S57Hazard.evaluateShape(csp: csp, attrs: f.attrs, isArea: table == .symbolized) {
            for k in ["lsP", "lsW", "lsC", "ac", "ap", "lc", "lcW"] { x[k] = nil }
            if let l = r.line { x["lsP"] = l.pattern; x["lsW"] = l.width; x["lsC"] = l.colour }
            if table == .symbolized, let c = r.areaColour { x["ac"] = c }
            if table == .symbolized, let p = r.areaPattern, S52HpglImages.has(pattern: p) { x["ap"] = "AP|" + p }
            if let lc = r.lowAccuracyLine, S52HpglImages.has(line: lc) { x["lc"] = "LC|" + lc; x["lcW"] = (S52HpglImages.lineHeight(lc) ?? 8).rounded(.up) + 1 }
            if let v = r.valueLabel { x["avl"] = S57GeoJSON.soundingLabel(v) }
            // 面的孤立危险物候选：中心点所在水深面的最大 DRVAL1（线不画 ISODGR51）
            if table == .symbolized, r.isolatedCandidate, let dv = r.depthValue, case .polygon(let rs)? = f.geometry,
               let c = S57GeoJSON.interiorPoint(rs), let h = S57Hazard.hostDepth(at: c, in: depthAreas) {
                x["iso"] = 1; x["dv"] = dv; x["hostD1"] = h
            }
        }
        return x
    }

    /// 色名 → 颜色的 MapLibre 匹配表达式（键为要素属性 `key`）。
    static func colourMatch(key: String, theme: ThemeMode, fallback: UIColor) -> NSExpression {
        colourMatch(keyExpr: NSExpression(forKeyPath: key), theme: theme, fallback: fallback)
    }
    static func colourMatch(keyExpr: NSExpression, theme: ThemeMode, fallback: UIColor) -> NSExpression {
        var dict: [NSExpression: NSExpression] = [:]
        for (t, _) in S52Palette.rgb(theme) { dict[NSExpression(forConstantValue: t)] = NSExpression(forConstantValue: S52Palette.color(t, theme)) }
        return NSExpression(forMLNMatchingKey: keyExpr, in: dict, default: NSExpression(forConstantValue: fallback))
    }
}
