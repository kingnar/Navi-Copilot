import UIKit
import NaviCore
import S57Kit
@preconcurrency import MapLibre

/// 选中的 S-57 物标摘要（供点击弹窗展示与一键提取泊位线）。
struct PickedS57Feature: Identifiable {
    let id = UUID()
    let acronym: String
    let chineseTitle: String
    let attributes: [(key: String, value: String)]
    let coordinates: [GeoPoint]
    var canExtractBerth: Bool {
        (acronym == "SLCONS" || acronym == "BERTHS" || acronym == "PONTON") && coordinates.count >= 2
    }
}

/// S-57 海图渲染层管理器：负责全要素（含 `DRGARE` 疏浚航道、`SLCONS` 码头、航道桥梁、AtoN 灯光与危险物）装载、主题配色、图幅比例尺/未更新提示与点击拾取。
@MainActor
final class S57MapLayer {
    private var chartSig = ""
    private var chartLayerIDs: [String] = []
    private var chartSourceIDs: [String] = []
    private var symbolTheme: ThemeMode?
    private var symbolPreset: S52Symbols.SizePreset?
    private var sectorImages: Set<String> = []
    var zoomBucket = 0
    func noteSectorImage(_ n: String) { sectorImages.insert(n) }

    struct ChartColors {
        let dry, shallow, deep, land, edge, contour, safeContour, coast, soundShallow, soundDeep, danger, slcons, fairway, restricted, bridge, aton: UIColor
    }

    private func colors(for theme: ThemeMode) -> ChartColors {
        func c(_ h: UInt32) -> UIColor {
            UIColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        }
        switch theme {
        case .day:
            return ChartColors(dry: c(0xD3E0A8), shallow: c(0x9EC5E6), deep: c(0xEAF2F8), land: c(0xE4D9B0), edge: c(0x8AA6BF),
                               contour: c(0x6B8CAE), safeContour: c(0x12335C), coast: c(0x5A4A30), soundShallow: c(0x12335C),
                               soundDeep: c(0x7C8A96), danger: c(0xB5179E), slcons: c(0x4A4A4A), fairway: c(0x3B7EA1),
                               restricted: c(0xC0392B), bridge: c(0x7E5109), aton: c(0xD35400))
        case .dusk:
            return ChartColors(dry: c(0x4A5230), shallow: c(0x24425E), deep: c(0x1B2A38), land: c(0x3A362C), edge: c(0x3E5A74),
                               contour: c(0x5A7A98), safeContour: c(0x9CC3FF), coast: c(0xA89878), soundShallow: c(0x9CC3FF),
                               soundDeep: c(0x6B7580), danger: c(0xD060C0), slcons: c(0x9098A0), fairway: c(0x5DADE2),
                               restricted: c(0xE74C3C), bridge: c(0xF5B041), aton: c(0xF39C12))
        case .night:
            return ChartColors(dry: c(0x2A1208), shallow: c(0x2A0808), deep: c(0x120000), land: c(0x3A0A0A), edge: c(0x501010),
                               contour: c(0x7A1C1C), safeContour: c(0xFF5050), coast: c(0xA03030), soundShallow: c(0xFF5050),
                               soundDeep: c(0x7A2020), danger: c(0xFF6A6A), slcons: c(0xB03A3A), fairway: c(0x8A2A2A),
                               restricted: c(0xFF3030), bridge: c(0xD04040), aton: c(0xFF5555))
        }
    }

    func resetSignature() {
        chartSig = ""; chartLayerIDs = []; chartSourceIDs = []; symbolTheme = nil; symbolPreset = nil
    }

    func apply(in style: MLNStyle, store: ChartStore?, theme: ThemeMode, baseStyle: BaseStyle) {
        guard let store else { return }
        // 绘制顺序（自下而上）：用途级别升序；同级里编制比例尺分母大的（小比例尺）在下、分母小的（大比例尺、更详细）在上，
        // 重叠处由更详细的图幅盖住（ECDIS 的覆盖优先规则）；其余按 id 稳定排序。
        let on = store.charts.filter(\.enabled).sorted { a, b in
            if a.intendedUsage != b.intendedUsage { return a.intendedUsage < b.intendedUsage }
            if a.compilationScale != b.compilationScale { return a.compilationScale > b.compilationScale }
            return a.id < b.id
        }
        let sig = on.map { "\($0.id):\($0.cacheVersion):\($0.edition).\($0.update):\($0.featureCount):\($0.incompleteRings)" }.joined(separator: ",")   // 同名重导入换版次后必须重装图层（审核 N-09）
        if sig != chartSig {
            chartSig = sig
            for id in chartLayerIDs { if let l = style.layer(withIdentifier: id) { style.removeLayer(l) } }
            for id in chartSourceIDs { if let x = style.source(withIdentifier: id) { style.removeSource(x) } }
            chartLayerIDs = []; chartSourceIDs = []
            guard let anchor = style.layer(withIdentifier: "s57-anchor") else { return }
            for ch in on {
                let sid = "s57-\(ch.id)"
                let src = MLNShapeSource(identifier: sid, url: store.geojsonURL(ch.id), options: nil)
                style.addSource(src); chartSourceIDs.append(sid)
                func add(_ l: MLNStyleLayer) {
                    l.minimumZoomLevel = max(l.minimumZoomLevel, 0)
                    style.insertLayer(l, below: anchor)
                    chartLayerIDs.append(l.identifier)
                }
                func fill(_ n: String) -> MLNFillStyleLayer { MLNFillStyleLayer(identifier: "\(sid)-\(n)", source: src) }
                func line(_ n: String) -> MLNLineStyleLayer { MLNLineStyleLayer(identifier: "\(sid)-\(n)", source: src) }

                // 1. 水深面（DEPARE + DRGARE）与陆地
                // S-52 SEABED01 依次覆盖：干出(DEPIT) → 0 m 以深(DEPVS) → 浅水等深线(DEPMS) → 安全等深线(DEPMD / 两色时 DEPDW) → 深水等深线(DEPDW)
                add(fill("it")); add(fill("vs")); add(fill("ms")); add(fill("md")); add(fill("dw")); add(fill("land"))
                add(fill("gfill"))   // 通用面填充（查找表 AC）
                add(fill("dpat"))    // 浅水图案 DIAMOND1（航海员选项）
                add(fill("gpat"))    // 通用面图案（查找表 AP）
                add(fill("zocf"))    // 数据质量区 CATZOC 图案（航海员选项）
                // DATCVR01：超比例尺图案（显示比例尺比图的编制比例尺更大时，在该图覆盖范围内铺 OVERSC01）与覆盖界限 HODATA01
                if let z = Self.overscaleZoom(ch) {
                    let ov = fill("ovsc")
                    ov.minimumZoomLevel = z
                    ov.fillPattern = NSExpression(forConstantValue: "AP|OVERSC01")
                    ov.predicate = NSPredicate(format: "class == 'M_COVR' AND CATCOV == 1 AND $geometryType == 'Polygon'")
                    add(ov)
                }
                let hd = line("hodata")
                hd.predicate = NSPredicate(format: "_edge == 1 AND class == 'M_COVR'")
                hd.linePattern = NSExpression(forConstantValue: "LC|HODATA01")
                add(hd)
                // 2. 航道/限制区/锚地与码头面
                add(fill("slconsFill"))
                add(line("zoce"))
                add(line("gSOLD")); add(line("gDASH")); add(line("gDOTT")); add(line("glc"))   // 通用线 / 面边界（查找表 LS）
                add(line("edge")); add(line("drgEdge")); add(line("contour")); add(line("safe")); add(line("safeEdge")); add(line("coast"))
                add(line("slcons")); add(line("slconsDash")); add(line("fairway")); add(line("restricted")); add(line("bridge"))

                // 3. 水深点（SCAMIN 分桶）
                for b in [0, 10, 12, 14, 16, 18] {
                    let sd = MLNSymbolStyleLayer(identifier: "\(sid)-sound-\(b)", source: src)
                    sd.minimumZoomLevel = Float(b)
                    // SNDFRM04：小数部分缩小并下沉。MapLibre 7.1.0 的富文本没有基线偏移，故整个水深值按名字即时画成图（`SND|A/B|整数|小数`，A = SNDG2 深色，B = SNDG1 灰）
                    sd.iconAllowsOverlap = NSExpression(forConstantValue: false)
                    sd.iconPadding = NSExpression(forConstantValue: 1)
                    sd.predicate = NSPredicate(format: "class == 'SOUNDG' AND zb == %d", b)
                    add(sd)
                }

                // 等深线数值标注（航海员选项）：沿线放
                let ctxt = MLNSymbolStyleLayer(identifier: "\(sid)-ctxt", source: src)
                ctxt.minimumZoomLevel = 12
                ctxt.symbolPlacement = NSExpression(forConstantValue: "line")
                ctxt.textFontSize = NSExpression(forConstantValue: 9.5)
                ctxt.textAllowsOverlap = NSExpression(forConstantValue: false)
                ctxt.text = NSExpression(format: "CAST(VALDCO, 'NSString')")
                add(ctxt)
                // 4. 泊位号 / 净空 / 灯质标签
                let txt = MLNSymbolStyleLayer(identifier: "\(sid)-labels", source: src)
                txt.minimumZoomLevel = 11
                txt.textFontSize = NSExpression(forConstantValue: 10.5)
                txt.textAllowsOverlap = NSExpression(forConstantValue: false)
                add(txt)

                // 5. 航标（BOY* / BCN* / LIGHTS）与水下危险物（OBSTRN / WRECKS / UWTROC）
                // S-52 点符号（查找表命中 `sym` 的点要素）；没有符号的航标 / 危险物仍由下面的圆点兜底
                let sym = MLNSymbolStyleLayer(identifier: "\(sid)-sym", source: src)
                sym.minimumZoomLevel = 10
                sym.iconImageName = NSExpression(forKeyPath: "sym")
                sym.iconAllowsOverlap = NSExpression(forConstantValue: true)
                sym.iconIgnoresPlacement = NSExpression(forConstantValue: true)
                sym.iconRotation = NSExpression(forKeyPath: "symRot")
                sym.iconRotationAlignment = NSExpression(forConstantValue: "map")
                sym.predicate = NSPredicate(format: "sym != nil")
                add(sym)
                // 孤立危险物（UDWHAZ）：深度 ≤ 安全等深线、且所在水深面 DRVAL1 ≥ 安全等深线的水下危险物，画 ISODGR51
                let iso = MLNSymbolStyleLayer(identifier: "\(sid)-iso", source: src)
                iso.minimumZoomLevel = 9
                iso.iconImageName = NSExpression(forConstantValue: "ISODGR51")
                iso.iconAllowsOverlap = NSExpression(forConstantValue: true)
                iso.iconIgnoresPlacement = NSExpression(forConstantValue: true)
                add(iso)

                // 定位质量低的水下危险物：叠加 QUAPOS01 / 02 / 03 或低精度问号（QUAPNT01）
                let qual = MLNSymbolStyleLayer(identifier: "\(sid)-qual", source: src)
                qual.minimumZoomLevel = 10
                qual.iconImageName = NSExpression(forKeyPath: "qsym")
                qual.iconAllowsOverlap = NSExpression(forConstantValue: true)
                qual.iconIgnoresPlacement = NSExpression(forConstantValue: true)
                qual.predicate = NSPredicate(format: "qsym != nil")
                add(qual)
                // 点要素名称（TE / TX 的 OBJNAM 等）与水下危险物的水深值
                let ptext = MLNSymbolStyleLayer(identifier: "\(sid)-ptext", source: src)
                ptext.minimumZoomLevel = 12
                ptext.text = NSExpression(forKeyPath: "lbl")
                ptext.textFontSize = NSExpression(forConstantValue: 10.5)
                ptext.textAnchor = NSExpression(forConstantValue: "left")
                ptext.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 1.1, dy: 0)))
                ptext.textAllowsOverlap = NSExpression(forConstantValue: false)
                ptext.predicate = NSPredicate(format: "lbl != nil AND $geometryType == 'Point'")
                add(ptext)
                let vtext = MLNSymbolStyleLayer(identifier: "\(sid)-vtext", source: src)
                vtext.minimumZoomLevel = 11
                vtext.text = NSExpression(forKeyPath: "vlbl")
                vtext.textFontSize = NSExpression(forConstantValue: 10.5)
                vtext.textAnchor = NSExpression(forConstantValue: "top-left")
                vtext.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0.7, dy: 0.5)))
                vtext.textAllowsOverlap = NSExpression(forConstantValue: false)
                add(vtext)

                // 线要素上的文字（查找表 TE / TX）：沿线放置
                let ltext = MLNSymbolStyleLayer(identifier: "\(sid)-ltext", source: src)
                ltext.minimumZoomLevel = 12
                ltext.text = NSExpression(forKeyPath: "lbl")
                ltext.textFontSize = NSExpression(forConstantValue: 10.5)
                ltext.symbolPlacement = NSExpression(forConstantValue: "line")
                ltext.textAllowsOverlap = NSExpression(forConstantValue: false)
                ltext.predicate = NSPredicate(format: "lbl != nil AND $geometryType == 'LineString'")
                add(ltext)

                let aton = MLNCircleStyleLayer(identifier: "\(sid)-aton", source: src)
                aton.minimumZoomLevel = 10
                aton.circleRadius = NSExpression(forConstantValue: 4.5)
                aton.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
                add(aton)

                let dg = MLNCircleStyleLayer(identifier: "\(sid)-danger", source: src)
                dg.minimumZoomLevel = 10
                dg.circleRadius = NSExpression(forConstantValue: 4.5)
                dg.circleStrokeWidth = NSExpression(forConstantValue: 1.8)
                add(dg)
            }
        }

        let c = colors(for: theme), sd = store.safetyDepth, sc = store.safetyContour
        func pal(_ t: String) -> UIColor { S52Palette.color(t, theme) }
        let shallowC = store.shallowContour, deepC = store.deepContour, four = store.fourShades
        let layoutExprs = S52Symbols.textLayout
        let lf = S52Symbols.lineFactor, plain = store.plainBoundaries
        let fontName = baseStyle == .offline ? "NotoSans-Regular" : "Noto Sans Regular"
        if symbolTheme != theme || symbolPreset != S52Symbols.sizePreset {
            symbolTheme = theme; symbolPreset = S52Symbols.sizePreset
            for n in sectorImages { style.removeImage(forName: n) }   // 颜色随主题变，旧弧图作废
            sectorImages = []
            for (n, img) in S52Symbols.images(for: theme) { style.setImage(img, forName: n) }
        }
        for ch in on {
            let sid = "s57-\(ch.id)"
            func f(_ n: String) -> MLNFillStyleLayer? { style.layer(withIdentifier: "\(sid)-\(n)") as? MLNFillStyleLayer }
            func l(_ n: String) -> MLNLineStyleLayer? { style.layer(withIdentifier: "\(sid)-\(n)") as? MLNLineStyleLayer }

            // 水深面着色（S-52 SEABED01，S-101 Lua 转述见 SPEC §9）：条件 cond(x) = 最小深度 ≥ x 且（无最大深度或最大深度 > x）；
            // 后画的层覆盖先画的。DRVAL1 缺失：DEPARE 按 −1 m 记为干出（S-101 取法）；DRGARE 取安全侧（OpenCPN 取法，两色 / 四色分别落在 DEPDW / DEPMD）【待核实】。
            func cond(_ x: Double) -> String { "class IN %@ AND DRVAL1 >= \(x) AND (DRVAL2 == nil OR DRVAL2 > \(x))" }
            let depthClasses = ["DEPARE", "DRGARE"]
            let drgNil = NSPredicate(format: "class == 'DRGARE' AND DRVAL1 == nil")
            func any(_ a: NSPredicate, _ b: NSPredicate) -> NSPredicate { NSCompoundPredicate(orPredicateWithSubpredicates: [a, b]) }
            f("it")?.predicate = NSPredicate(format: "class IN %@ AND NOT (class == 'DRGARE' AND DRVAL1 == nil)", depthClasses)
            f("it")?.fillColor = NSExpression(forConstantValue: pal("DEPIT"))
            f("vs")?.predicate = NSPredicate(format: cond(0), depthClasses)
            f("vs")?.fillColor = NSExpression(forConstantValue: pal("DEPVS"))
            f("ms")?.predicate = four ? NSPredicate(format: cond(shallowC), depthClasses) : NSPredicate(format: "class == '_none'")
            f("ms")?.fillColor = NSExpression(forConstantValue: pal("DEPMS"))
            f("md")?.predicate = four ? any(NSPredicate(format: cond(sd), depthClasses), drgNil) : NSPredicate(format: "class == '_none'")
            f("md")?.fillColor = NSExpression(forConstantValue: pal("DEPMD"))
            f("dw")?.predicate = four ? NSPredicate(format: cond(deepC), depthClasses) : any(NSPredicate(format: cond(sd), depthClasses), drgNil)
            f("dw")?.fillColor = NSExpression(forConstantValue: pal("DEPDW"))
            if let g = f("gfill") {
                g.predicate = NSPredicate(format: plain ? "pAc != nil OR (ac != nil AND pLsP == nil)" : "ac != nil")
                g.fillColor = plain ? S52Symbols.colourMatch(keyExpr: NSExpression(format: "TERNARY(pAc != nil, pAc, ac)"), theme: theme, fallback: .clear)
                                    : S52Symbols.colourMatch(key: "ac", theme: theme, fallback: .clear)
            }
            if let g = f("gpat") {
                g.predicate = NSPredicate(format: plain ? "class == '_none'" : "ap != nil")
                g.fillPattern = NSExpression(forKeyPath: "ap")
            }
            if let g = l("glc") {
                g.predicate = NSPredicate(format: plain ? "class == '_none'" : "lc != nil")
                g.linePattern = NSExpression(forKeyPath: "lc")
                g.lineWidth = NSExpression(format: "lcW * %f", lf)
            }
            for (n, pat, dash) in [("gSOLD", "SOLD", [Double]()), ("gDASH", "DASH", [5.0, 3.0]), ("gDOTT", "DOTT", [1.0, 2.0])] {
                guard let g = l(n) else { continue }
                g.predicate = plain ? NSPredicate(format: "pLsP == %@ OR (pLsP == nil AND lsP == %@)", pat, pat) : NSPredicate(format: "lsP == %@", pat)
                g.lineColor = plain ? S52Symbols.colourMatch(keyExpr: NSExpression(format: "TERNARY(pLsC != nil, pLsC, lsC)"), theme: theme, fallback: pal("CHBLK"))
                                    : S52Symbols.colourMatch(key: "lsC", theme: theme, fallback: pal("CHBLK"))
                g.lineWidth = NSExpression(format: "%@ * %f", plain ? NSExpression(format: "TERNARY(pLsW != nil, pLsW, lsW)") : NSExpression(forKeyPath: "lsW"), 0.6 * lf)
                if !dash.isEmpty { g.lineDashPattern = NSExpression(forConstantValue: dash) }
            }
            f("land")?.predicate = NSPredicate(format: "class == 'LNDARE'")
            f("land")?.fillColor = NSExpression(forConstantValue: pal("LANDA"))
            f("slconsFill")?.predicate = NSPredicate(format: "class == '_none'")   // NOAA / S-52 的 SLCONS03 不填充，只画边线
            f("slconsFill")?.fillColor = NSExpression(forConstantValue: c.slcons.withAlphaComponent(0.22))

            l("edge")?.predicate = NSPredicate(format: "_edge == 1 AND class == 'LNDARE'")
            l("edge")?.lineColor = NSExpression(forConstantValue: pal("CSTLN")); l("edge")?.lineWidth = NSExpression(forConstantValue: 0.6 * lf)
            // 疏浚区边界：虚线（DRGARE01 的 LS(DASH,1,CHGRF)）
            l("drgEdge")?.predicate = NSPredicate(format: "_edge == 1 AND class == 'DRGARE'")
            l("drgEdge")?.lineColor = NSExpression(forConstantValue: pal("CHGRD")); l("drgEdge")?.lineWidth = NSExpression(forConstantValue: 1 * lf)
            l("drgEdge")?.lineDashPattern = NSExpression(forConstantValue: [4, 3])

            let safeV = sc ?? -9999.0
            l("contour")?.predicate = NSPredicate(format: "class == 'DEPCNT' AND (VALDCO != %f)", safeV)
            l("contour")?.lineColor = NSExpression(forConstantValue: pal("DEPCN")); l("contour")?.lineWidth = NSExpression(forConstantValue: 0.8 * lf)
            l("safe")?.predicate = NSPredicate(format: "class == 'DEPCNT' AND VALDCO == %f", safeV)
            l("safe")?.lineColor = NSExpression(forConstantValue: pal("DEPSC")); l("safe")?.lineWidth = NSExpression(forConstantValue: 2 * lf)
            // 安全等深线（DEPARE03 逻辑）：与 `S57DepthEdge.isSafetyContour` 同一组条件，数据里没有该值的 DEPCNT 时也能画出
            l("safeEdge")?.predicate = NSPredicate(format: "class == '_SE' AND (vc == %f OR (dB != nil AND dA < %f AND dB >= %f) OR (land == 1 AND dA >= %f))", sd, sd, sd, sd)
            l("safeEdge")?.lineColor = NSExpression(forConstantValue: pal("DEPSC")); l("safeEdge")?.lineWidth = NSExpression(forConstantValue: 2 * lf)
            l("coast")?.predicate = NSPredicate(format: "class == 'COALNE'")
            l("coast")?.lineColor = NSExpression(forConstantValue: pal("CSTLN")); l("coast")?.lineWidth = NSExpression(forConstantValue: 1.2 * lf)

            // SLCONS03：建造中（CONDTN 1 / 2）或水位类别 3 / 4（半潮 / 常淹）画虚线，其余画实线
            let slDash = "(class == 'SLCONS' AND (CONDTN IN {1, 2} OR WATLEV IN {3, 4}))"
            l("slcons")?.predicate = NSPredicate(format: "class IN %@ AND NOT \(slDash)", ["SLCONS", "BERTHS", "PONTON", "MORFAC"])
            l("slcons")?.lineColor = NSExpression(forConstantValue: c.slcons); l("slcons")?.lineWidth = NSExpression(forConstantValue: 1.8 * lf)
            if let d = l("slconsDash") {
                d.predicate = NSPredicate(format: slDash)
                d.lineColor = NSExpression(forConstantValue: c.slcons); d.lineWidth = NSExpression(forConstantValue: 1.4 * lf)
                d.lineDashPattern = NSExpression(forConstantValue: [4, 3])
            }
            l("fairway")?.predicate = NSPredicate(format: "class == '_none'")   // 已由通用线层（查找表 LS / LC）接管
            l("fairway")?.lineColor = NSExpression(forConstantValue: c.fairway)
            l("fairway")?.lineWidth = NSExpression(forConstantValue: 1.1 * lf)
            l("fairway")?.lineDashPattern = NSExpression(forConstantValue: [4, 3])
            l("restricted")?.predicate = NSPredicate(format: "class == '_none'")   // 同上
            l("restricted")?.lineColor = NSExpression(forConstantValue: c.restricted)
            l("restricted")?.lineWidth = NSExpression(forConstantValue: 1.2 * lf)
            l("restricted")?.lineDashPattern = NSExpression(forConstantValue: [2, 2])
            l("bridge")?.predicate = NSPredicate(format: "class IN %@", ["BRIDGE", "CBLOHD"])
            l("bridge")?.lineColor = NSExpression(forConstantValue: c.bridge); l("bridge")?.lineWidth = NSExpression(forConstantValue: 2.2 * lf)

            for b in [0, 10, 12, 14, 16, 18] {
                let s = style.layer(withIdentifier: "\(sid)-sound-\(b)") as? MLNSymbolStyleLayer
                // SNDFRM04：≤ 安全水深用 SNDG2（深色，图名 A），其余 SNDG1（灰，图名 B）
                s?.iconImageName = NSExpression(format: "TERNARY(depth <= %f, sa, sb)", sd)
            }
            if let lbl = style.layer(withIdentifier: "\(sid)-labels") as? MLNSymbolStyleLayer {
                // 仅重要文字时：泊位名（组 29）与灯质（组 23）隐藏，桥梁净空保留（OpenCPN 规则：组号 ≥ 20 隐藏）
            lbl.predicate = NSPredicate(format: "class IN %@", store.showAllText ? ["BERTHS", "BRIDGE", "CBLOHD", "LIGHTS"] : ["BRIDGE", "CBLOHD"])
                lbl.text = NSExpression(format: "TERNARY(berthLabel != nil, berthLabel, TERNARY(clrLabel != nil, clrLabel, lightLabel))")
                lbl.textFontNames = NSExpression(forConstantValue: [fontName])
                lbl.textColor = NSExpression(forConstantValue: c.safeContour)
                lbl.textHaloColor = NSExpression(forConstantValue: pal("DEPDW").withAlphaComponent(0.9))
                lbl.textHaloWidth = NSExpression(forConstantValue: 1.2)
                lbl.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: -1.1)))
            }
            let isoCond = "iso == 1 AND dv <= \(sd) AND hostD1 >= \(sd)"
            if let sy = style.layer(withIdentifier: "\(sid)-sym") as? MLNSymbolStyleLayer {
                sy.predicate = NSPredicate(format: "sym != nil AND NOT (\(isoCond))")
                // 沉船有 VALSOU 时：浅于安全等深线用 DANGER51，否则 DANGER52（OpenCPN WRECKS02 的取法）
                let base = "TERNARY(symS != nil AND VALSOU != nil AND VALSOU < \(sd), symS, sym)"
                sy.iconImageName = NSExpression(format: store.simplifiedSymbols ? "TERNARY(symSimp != nil, symSimp, \(base))" : base)
            }
            for n in ["ptext", "vtext", "ltext"] {
                guard let t = style.layer(withIdentifier: "\(sid)-\(n)") as? MLNSymbolStyleLayer else { continue }
                t.textFontNames = NSExpression(forConstantValue: [fontName])
                t.textHaloColor = NSExpression(forConstantValue: pal("DEPDW").withAlphaComponent(0.85)); t.textHaloWidth = NSExpression(forConstantValue: 1.2)
                if n == "ltext" { t.textColor = NSExpression(forConstantValue: pal("CHBLK")); continue }
                if n == "ptext" {
                    t.textColor = S52Symbols.colourMatch(key: "tc", theme: theme, fallback: pal("CHBLK"))   // TE / TX 指定的文字色
                    t.textAnchor = layoutExprs.anchor; t.textOffset = layoutExprs.offset
                    t.symbolSortKey = NSExpression(format: "TERNARY(tk != nil, tk, 1)")
                }
                else {
                    // 孤立危险物不再另写水深值；深度 ≤ 安全水深用 SNDG2，否则 SNDG1（同 SNDFRM04 的取色）
                    t.predicate = NSPredicate(format: "vlbl != nil AND NOT (\(isoCond))")
                    t.textColor = NSExpression(format: "TERNARY(VALSOU <= %f, %@, %@)", sd, pal("SNDG2"), pal("SNDG1"))
                }
            }
            (style.layer(withIdentifier: "\(sid)-iso") as? MLNSymbolStyleLayer)?.predicate = NSPredicate(format: isoCond)
            if let at = style.layer(withIdentifier: "\(sid)-aton") as? MLNCircleStyleLayer {
                at.predicate = NSPredicate(format: "sym == nil AND vo == nil AND $geometryType == 'Point' AND class IN %@", ["LIGHTS", "BOYLAT", "BOYCAR", "BOYISD", "BOYSAW", "BOYSPP", "BCNLAT", "BCNCAR", "BCNISD", "BCNSAW", "BCNSPP", "MORFAC"])
                at.circleColor = NSExpression(forConstantValue: c.aton)
                at.circleStrokeColor = NSExpression(forConstantValue: pal("DEPDW"))
            }
            let dg = style.layer(withIdentifier: "\(sid)-danger") as? MLNCircleStyleLayer
            dg?.predicate = NSPredicate(format: "sym == nil AND vo == nil AND $geometryType == 'Point' AND NOT (\(isoCond)) AND class IN %@", ["OBSTRN", "WRECKS", "UWTROC"])
            dg?.circleColor = NSExpression(forConstantValue: UIColor.clear)
            dg?.circleStrokeColor = NSExpression(forConstantValue: c.danger)

            // 文字大小随尺寸档
            let tfs = S52Symbols.textFactor
            for (n, base) in [("ctxt", 9.5), ("labels", 10.5), ("ptext", 10.5), ("vtext", 10.5), ("ltext", 10.5)] {
                (style.layer(withIdentifier: "\(sid)-\(n)") as? MLNSymbolStyleLayer)?.textFontSize = NSExpression(forConstantValue: base * tfs)
            }
            // —— 航海员选项（B6）——
            l("hodata")?.lineWidth = NSExpression(forConstantValue: ((S52HpglImages.lineHeight("HODATA01") ?? 8).rounded(.up) + 1) * lf)
            // 浅水图案 DIAMOND1：两色时 = 浅于安全水深的水深面，四色时 = 浅于浅水等深线的（干出之外）
            if let d = f("dpat") {
                let lim = four ? shallowC : sd
                d.predicate = store.shallowPattern
                    ? NSPredicate(format: "class IN %@ AND DRVAL1 >= 0 AND ((DRVAL2 != nil AND DRVAL2 <= %f) OR (DRVAL2 == nil AND DRVAL1 < %f))", depthClasses, lim, lim)
                    : NSPredicate(format: "class == '_none'")
                d.fillPattern = NSExpression(forConstantValue: "AP|DIAMOND1")
            }
            // 数据质量区 CATZOC：图案 + 虚线边界
            if let z = f("zocf") {
                z.predicate = store.showQuality ? NSPredicate(format: "zap != nil AND $geometryType == 'Polygon'") : NSPredicate(format: "class == '_none'")
                z.fillPattern = NSExpression(forKeyPath: "zap")
            }
            if let z = l("zoce") {
                z.predicate = store.showQuality ? NSPredicate(format: "_edge == 1 AND zap != nil") : NSPredicate(format: "class == '_none'")
                z.lineColor = NSExpression(forConstantValue: pal("CHGRD")); z.lineWidth = NSExpression(forConstantValue: 1.2 * lf)
                z.lineDashPattern = NSExpression(forConstantValue: [5.0, 3.0])
            }
            // 等深线数值标注
            if let t = style.layer(withIdentifier: "\(sid)-ctxt") as? MLNSymbolStyleLayer {
                t.predicate = store.contourLabels ? NSPredicate(format: "class == 'DEPCNT' AND VALDCO != nil") : NSPredicate(format: "class == '_none'")
                t.textFontNames = NSExpression(forConstantValue: [fontName])
                t.textColor = NSExpression(forConstantValue: pal("DEPCN"))
                t.textHaloColor = NSExpression(forConstantValue: pal("DEPDW").withAlphaComponent(0.85)); t.textHaloWidth = NSExpression(forConstantValue: 1.2)
            }

            // SCAMIN 门控：要素的 `zb`（最小可见缩放桶）≤ 当前缩放桶才显示；缩放桶变化时由 MapController 重新 apply。
            // （MapLibre 7.1.0 的 filter 里不能用 ["zoom"]，故用桶 + 重设谓词。）
            let gated = ["it", "vs", "ms", "md", "dw", "land", "edge", "drgEdge", "contour", "coast", "bridge", "sound-0", "sound-10", "sound-12", "sound-14", "sound-16", "sound-18", "gfill", "gpat", "dpat", "zocf", "zoce", "ctxt", "gSOLD", "gDASH", "gDOTT", "glc", "slcons", "slconsDash", "sym", "iso", "qual", "ptext", "vtext", "ltext", "labels", "aton", "danger"]
            let scaleP = NSPredicate(format: "zb <= %d AND (dc == nil OR dc <= %d)", zoomBucket, store.displayCategory)
            let textP = store.showAllText ? nil : NSPredicate(format: "tg == nil OR tg < 20")
            for n in gated {
                guard let layer = style.layer(withIdentifier: "\(sid)-\(n)") as? MLNVectorStyleLayer else { continue }
                var parts = [scaleP]
                if n == "ptext" || n == "ltext", let textP { parts.append(textP) }
                if let base = layer.predicate { parts.insert(base, at: 0) }
                layer.predicate = parts.count == 1 ? parts[0] : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
            }
        }
    }

    /// 超比例尺起始缩放：显示比例尺分母 < 该图编制比例尺分母时为超比例尺；按图幅中心纬度换算（1 级缩放 = 分母减半）。
    /// 阈值取「显示比例尺比编制比例尺更大」即 1 倍，与顶栏提示一致【待核实：S-52 原文是否另有倍数】。
    static func overscaleZoom(_ ch: ChartInfo) -> Float? {
        guard ch.compilationScale > 0, ch.bbox.count == 4 else { return nil }
        let lat = (ch.bbox[1] + ch.bbox[3]) / 2
        let den10 = ChartStore.displayScale(zoom: 10, lat: lat)
        return Float(10 + log2(den10 / Double(ch.compilationScale)))
    }

    /// 当前缩放对应的 SCAMIN 桶（与 `ChartStore.scaminBucket` 的 0 / 10 / 12 / 14 / 16 / 18 一致）。
    static func bucket(forZoom z: Double) -> Int { [18, 16, 14, 12, 10].first { z >= Double($0) } ?? 0 }

    func chartHint(for mapView: MLNMapView, store: ChartStore?) -> String? {
        guard let store else { return nil }
        let ctr = mapView.centerCoordinate
        let here = store.charts.filter { $0.enabled && $0.covers(lat: ctr.latitude, lon: ctr.longitude) }
        guard let top = here.max(by: { $0.intendedUsage < $1.intendedUsage }) else { return nil }
        var parts: [String] = []
        let den = ChartStore.displayScale(zoom: mapView.zoomLevel, lat: ctr.latitude)
        if top.compilationScale > 0, den < Double(top.compilationScale) {
            parts.append(String(format: "超比例尺（图 1:%d，当前约 1:%.0f）", top.compilationScale, den))
        }
        for c in here where c.hasUnappliedUpdates {
            parts.append("\(c.id) 未更新（EDTN \(c.edition) UPDN \(c.update) ISDT \(c.issueDate)，含 \(c.unappliedCount) 个未应用的更新文件）")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "；")
    }

    /// 命中当前点击屏幕坐标处的 S-57 物标（优先线/点助航设施，其次水深与面要素）。
    func pickFeatures(at point: CGPoint, in mapView: MLNMapView) -> [PickedS57Feature] {
        let ids = Set(chartLayerIDs)
        guard !ids.isEmpty else { return [] }
        let rect = CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
        let raw = mapView.visibleFeatures(in: rect, styleLayerIdentifiers: ids)
        var out: [PickedS57Feature] = []
        var seen: Set<String> = []
        for f in raw {
            let cls = (f.attributes["class"] as? String) ?? ""
            if cls.isEmpty || cls == "SOUNDG" || cls.hasPrefix("_") { continue }
            let rcid = (f.attributes["rcid"] as? Int) ?? 0
            let key = "\(cls)-\(rcid)"
            if seen.contains(key) { continue }
            seen.insert(key)

            var attrs: [(String, String)] = []
            for (k, v) in f.attributes.sorted(by: { $0.key < $1.key }) {
                if k == "class" || k == "zb" || k == "_edge" || k == "rcid" || k == "objl" { continue }
                attrs.append((k, "\(v)"))
            }
            var coords: [GeoPoint] = []
            if let line = f as? MLNPolylineFeature {
                let cnt = Int(line.pointCount)
                if cnt >= 2 {
                    let ptr = line.coordinates
                    coords = (0..<cnt).map { GeoPoint(lat: ptr[$0].latitude, lon: ptr[$0].longitude) }
                }
            }
            out.append(PickedS57Feature(acronym: cls, chineseTitle: S57Portrayal.chineseName(for: cls), attributes: attrs, coordinates: coords))
            if out.count >= 8 { break }
        }
        return out.sorted { lhs, rhs in
            (lhs.canExtractBerth ? 0 : 1) < (rhs.canExtractBerth ? 0 : 1)
        }
    }
}
