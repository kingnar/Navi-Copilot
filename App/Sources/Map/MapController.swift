import UIKit
import SwiftUI
import NaviCore
@preconcurrency import MapLibre

enum OrientationMode: String, CaseIterable, Identifiable {
    case north, headUp
    var id: String { rawValue }
    var title: String { self == .north ? "北向上" : "艏向上" }
}

/// 地图控制器：自管本船与 AIS 的 `MLNShapeSource`，按层节流写入（SPEC：本船靠泊模式 10 Hz、其余 2 Hz；AIS ≤ 2 Hz）。
/// 不经 SwiftUI 观察，直接定时取模型最新帧。
@MainActor
final class MapController: NSObject, @preconcurrency MLNMapViewDelegate {
    weak var model: ConnectionModel?
    private(set) var mapView: MLNMapView?
    private var ownSource: MLNShapeSource?
    private var aisSource: MLNShapeSource?
    private var aisVecSource: MLNShapeSource?
    private var timer: Timer?
    private var tickCount = 0
    private var styleReady = false
    private var pendingTiles: [(spec: TileSourceSpec, tiles: ResolvedTiles)] = []
    private var tileLayerIDs: [String] = []

    var theme: ThemeMode = .day { didSet { if oldValue != theme { applyTheme() } } }
    var orientation: OrientationMode = .north
    var selection = StyleSelection() {
        didSet {
            guard oldValue != selection, mapView != nil else { return }
            if oldValue.loadID == selection.loadID { applyOWVisibility(); return }   // 只改了 Seascape 显隐
            loadStyle()
        }
    }
    var baseStyle: BaseStyle { selection.base }
    private var styleTask: Task<Void, Never>?

    private func loadStyle() {
        guard let m = mapView else { return }
        styleReady = false
        styleTask?.cancel()
        if selection.mapTilerVector, let key = selection.key {
            styleTask = Task { [weak self] in
                do {
                    let u = try await MapTilerVectorStyle.build(key: key)
                    guard !Task.isCancelled else { return }
                    self?.mapView?.styleURL = u
                } catch {
                    MapTilerVectorStyle.cleanup()
                    self?.styleFailed?("MapTiler 矢量样式生成失败：\(error.localizedDescription)")
                }
            }
        } else if selection.base == .openWaters, OpenWatersStyle.isSeamap(selection.url), let remote = selection.url {
            MapTilerVectorStyle.cleanup()
            styleTask = Task { [weak self] in
                let u = (try? await OpenWatersStyle.build(from: remote)) ?? remote   // 取不到补丁版就用原样式（无航标图标）
                guard !Task.isCancelled else { return }
                self?.mapView?.styleURL = u
            }
        } else {
            MapTilerVectorStyle.cleanup()
            m.styleURL = selection.url ?? BaseStyle.offlineURL
        }
    }

    private func applyOWVisibility() {
        guard styleReady, baseStyle == .openWaters, let style = mapView?.style else { return }
        for id in StyleSelection.seascapeLayerIDs { style.layer(withIdentifier: id)?.isVisible = !selection.hideSeascapeLayers }
    }
    /// 在线样式加载失败：调用方据此退回离线并提示。
    var styleFailed: ((String) -> Void)?
    private var anchorID = "background"
    var berthStore: BerthStore?
    var routeStore: RouteStore?
    var chartStore: ChartStore? { didSet { applyCharts() } }
    /// 视野内海图提示（超比例尺 / 未更新），nil = 无。
    var chartHint: ((String?) -> Void)?
    private var chartSig = ""
    private var chartLayerIDs: [String] = []
    private var chartSourceIDs: [String] = []
    private var routeSource: MLNShapeSource?
    private var trackSource: MLNShapeSource?
    private var wxSource: MLNShapeSource?
    private var wxImages: [String] = []
    private var wxPoints: [WxPoint] = []
    private var wxKinds: (wind: Bool, pressure: Bool, waves: Bool, currents: Bool) = (false, false, false, false)
    private var trackRev = -1
    var trackLog: TrackLog?
    /// 视野变化（天气格点刷新用）。
    var onRegionChange: ((MLNCoordinateBounds) -> Void)?
    /// 画泊位线模式下的地图点击。
    var onMapTap: ((CLLocationCoordinate2D) -> Void)?
    private var berthSource: MLNShapeSource?
    /// 本船当前位置（供建线时判定水域侧）。
    var ownPosition: GeoPoint? {
        guard let p = model?.snapshot.position?.value else { return nil }
        return GeoPoint(lat: p.latitude, lon: p.longitude)
    }
    var follow = true
    var frameLog: ((Double) -> Void)?

    // 帧率统计（主线程 CADisplayLink）
    private var link: CADisplayLink?
    private var frames = 0
    private var fpsStart = CACurrentMediaTime()

    func attach(_ map: MLNMapView) {
        mapView = map
        map.delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        map.addGestureRecognizer(tap)
        if selection.base != .offline { loadStyle() }   // 先于 attach 设置的样式
        map.preferredFramesPerSecond = .init(rawValue: 30)
        timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer!, forMode: .common)
        link = CADisplayLink(target: self, selector: #selector(onFrame))
        link?.add(to: .main, forMode: .common)
    }

    func detach() { timer?.invalidate(); link?.invalidate() }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        guard let map = mapView, berthStore?.drawing == true else { return }
        onMapTap?(map.convert(g.location(in: map), toCoordinateFrom: map))
    }

    @objc private func onFrame() {
        frames += 1
        let now = CACurrentMediaTime()
        if now - fpsStart >= 2 {
            let fps = Double(frames) / (now - fpsStart)
            frames = 0; fpsStart = now
            frameLog?(fps)
        }
    }

    // MARK: 样式

    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        MapTilerVectorStyle.cleanup()   // 样式文件含密钥，加载完立即删
        if baseStyle == .openWaters {
            for id in StyleSelection.seascapeLayerIDs { style.layer(withIdentifier: id)?.isVisible = !selection.hideSeascapeLayers }
        }
        // 离线底图：全球 50m 垫底 + 中国周边 10m（z≥6）；同色填充，10m 裁剪边不可见。
        if baseStyle == .offline, let bg = style.layer(withIdentifier: "background"),
           let u50 = Bundle.main.url(forResource: "land50", withExtension: "geojson", subdirectory: "style/basemap"),
           let u10 = Bundle.main.url(forResource: "land10_cn", withExtension: "geojson", subdirectory: "style/basemap") {
            let s50 = MLNShapeSource(identifier: "land50", url: u50, options: nil)
            let s10 = MLNShapeSource(identifier: "land10", url: u10, options: nil)
            style.addSource(s50); style.addSource(s10)
            let l50 = MLNFillStyleLayer(identifier: "land", source: s50)
            style.insertLayer(l50, above: bg)
            let l10 = MLNFillStyleLayer(identifier: "land10", source: s10)
            l10.minimumZoomLevel = 6
            style.insertLayer(l10, above: l50)
        }
        #if DEBUG
        // 验收钩子：`-debugCamera "lat,lon,zoom"` 启动参数把镜头摆到指定位置（仅 DEBUG 构建）
        if let c = UserDefaults.standard.string(forKey: "debugCamera")?.split(separator: ",").compactMap({ Double($0) }), c.count == 3 {
            follow = false
            mapView.setCenter(CLLocationCoordinate2D(latitude: c[0], longitude: c[1]), zoomLevel: c[2], animated: false)
        }
        #endif
        // 叠加栅格图层的锚点 = 底图最上一层（离线时为 land10）
        anchorID = style.layers.last?.identifier ?? "background"
        // S-57 图层夹在底图与叠加栅格之间：叠加层 > S-57 > 底图（SPEC）
        chartSig = ""; chartLayerIDs = []; chartSourceIDs = []
        let ca = MLNBackgroundStyleLayer(identifier: "s57-anchor")
        ca.backgroundOpacity = NSExpression(forConstantValue: 0)
        if let a = style.layer(withIdentifier: anchorID) { style.insertLayer(ca, above: a) } else { style.addLayer(ca) }
        anchorID = "s57-anchor"
        let own = MLNShapeSource(identifier: "own", shape: nil, options: nil)
        let ais = MLNShapeSource(identifier: "ais", shape: nil, options: nil)
        let vec = MLNShapeSource(identifier: "ais-vec", shape: nil, options: nil)
        [own, ais, vec].forEach { style.addSource($0) }
        ownSource = own; aisSource = ais; aisVecSource = vec

        let wx = MLNShapeSource(identifier: "wx", shape: nil, options: nil)
        style.addSource(wx); wxSource = wx
        for (k, off) in [("wind", CGVector(dx: -18, dy: -14)), ("pressure", CGVector(dx: 18, dy: -14)), ("waves", CGVector(dx: -18, dy: 18)), ("current", CGVector(dx: 18, dy: 18))] {
            let l = MLNSymbolStyleLayer(identifier: "wx-\(k)", source: wx)
            l.predicate = NSPredicate(format: "kind == %@", k)
            l.iconImageName = NSExpression(forKeyPath: "icon")
            l.iconAllowsOverlap = NSExpression(forConstantValue: true)
            l.iconIgnoresPlacement = NSExpression(forConstantValue: true)
            l.iconScale = NSExpression(forConstantValue: 0.8)
            l.iconOffset = NSExpression(forConstantValue: NSValue(cgVector: off))
            style.addLayer(l)
        }
        let trk = MLNShapeSource(identifier: "track", shape: nil, options: nil)
        style.addSource(trk); trackSource = trk; trackRev = -1
        let tl = MLNLineStyleLayer(identifier: "track-line", source: trk)
        tl.lineWidth = NSExpression(forConstantValue: 2)
        tl.lineOpacity = NSExpression(forConstantValue: 0.7)
        style.addLayer(tl)
        let route = MLNShapeSource(identifier: "route", shape: nil, options: nil)
        style.addSource(route); routeSource = route
        let rl = MLNLineStyleLayer(identifier: "route-line", source: route)
        rl.predicate = NSPredicate(format: "kind == 'line'")
        rl.lineWidth = NSExpression(forConstantValue: 2.5)
        rl.lineDashPattern = NSExpression(forConstantValue: [2, 1])
        style.addLayer(rl)
        let rp = MLNCircleStyleLayer(identifier: "route-wp", source: route)
        rp.predicate = NSPredicate(format: "kind == 'wp'")
        rp.circleRadius = NSExpression(forConstantValue: 4)
        rp.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
        style.addLayer(rp)
        let berth = MLNShapeSource(identifier: "berth", shape: nil, options: nil)
        style.addSource(berth); berthSource = berth
        let bl = MLNLineStyleLayer(identifier: "berth-line", source: berth)
        bl.predicate = NSPredicate(format: "kind != 'draftpt'")
        bl.lineWidth = NSExpression(forConstantValue: 3)
        style.addLayer(bl)
        let bp = MLNCircleStyleLayer(identifier: "berth-draft", source: berth)
        bp.predicate = NSPredicate(format: "kind == 'draftpt'")
        bp.circleRadius = NSExpression(forConstantValue: 6)
        bp.circleStrokeWidth = NSExpression(forConstantValue: 2)
        style.addLayer(bp)

        for lvl in ["danger", "caution"] {
            let vl = MLNLineStyleLayer(identifier: "ais-vec-\(lvl)", source: vec)
            vl.predicate = NSPredicate(format: "level == %@", lvl)
            vl.lineWidth = NSExpression(forConstantValue: lvl == "danger" ? 2.4 : 1.6)
            if lvl == "caution" { vl.lineDashPattern = NSExpression(forConstantValue: [3, 2]) }   // 线型也区分级别
            style.addLayer(vl)
        }

        let sym = MLNSymbolStyleLayer(identifier: "ais", source: ais)
        sym.iconImageName = NSExpression(forKeyPath: "icon")
        sym.iconRotation = NSExpression(forKeyPath: "rot")
        sym.iconRotationAlignment = NSExpression(forConstantValue: "map")
        sym.iconAllowsOverlap = NSExpression(forConstantValue: true)
        sym.iconIgnoresPlacement = NSExpression(forConstantValue: true)
        style.addLayer(sym)

        let hull = MLNFillStyleLayer(identifier: "own-hull", source: own)
        hull.predicate = NSPredicate(format: "kind == 'hull'")
        style.addLayer(hull)
        let hullLine = MLNLineStyleLayer(identifier: "own-hull-line", source: own)
        hullLine.predicate = NSPredicate(format: "kind == 'hull'")
        hullLine.lineWidth = NSExpression(forConstantValue: 1.5)
        style.addLayer(hullLine)
        // 艏向线 / 航迹线按趋势（平稳 / 左 / 右）× 强弱分层着色；线型随趋势变化，红光单色下仍可分辨左右
        for kind in ["heading", "cog"] {
            for tr in ["steady", "port", "starboard"] {
                for st in [0, 1] {
                    let l = MLNLineStyleLayer(identifier: "own-\(kind)-\(tr)-\(st)", source: own)
                    l.predicate = NSPredicate(format: "kind == %@ AND tr == %@ AND st == %d", kind, tr, st)
                    l.lineWidth = NSExpression(forConstantValue: (kind == "heading" ? 2.0 : 1.5) * (st == 1 ? 1.7 : 1.0))
                    switch tr {
                    case "port": l.lineDashPattern = NSExpression(forConstantValue: [4, 2])
                    case "starboard": l.lineDashPattern = NSExpression(forConstantValue: [1, 2])
                    default: if kind == "cog" { l.lineDashPattern = NSExpression(forConstantValue: [2, 2]) }
                    }
                    style.addLayer(l)
                }
            }
        }
        let pr = MLNLineStyleLayer(identifier: "own-pred", source: own)
        pr.predicate = NSPredicate(format: "kind == 'pred'")
        pr.lineWidth = NSExpression(forConstantValue: 2.0)
        style.addLayer(pr)
        let ph = MLNLineStyleLayer(identifier: "own-predhull", source: own)
        ph.predicate = NSPredicate(format: "kind == 'predhull'")
        ph.lineWidth = NSExpression(forConstantValue: 1.5)
        ph.lineDashPattern = NSExpression(forConstantValue: [3, 2])
        style.addLayer(ph)
        // 助泊：首 / 中 / 尾速度矢量（左红右绿；左 = 短划线，右 = 点线，无横移 = 实线）
        for side in ["steady", "port", "starboard"] {
            let l = MLNLineStyleLayer(identifier: "own-vec-\(side)", source: own)
            l.predicate = NSPredicate(format: "kind == 'vec' AND side == %@", side)
            l.lineWidth = NSExpression(forConstantValue: 3.0)
            if side == "port" { l.lineDashPattern = NSExpression(forConstantValue: [4, 2]) }
            if side == "starboard" { l.lineDashPattern = NSExpression(forConstantValue: [1, 2]) }
            style.addLayer(l)
        }
        for (pt, r) in [("bow", 7.0), ("mid", 5.0), ("stern", 3.0)] {   // 首 > 中 > 尾，圆点由大到小
            let d = MLNCircleStyleLayer(identifier: "own-vdot-\(pt)", source: own)
            d.predicate = NSPredicate(format: "kind == 'vdot' AND pt == %@", pt)
            d.circleRadius = NSExpression(forConstantValue: r)
            d.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
            style.addLayer(d)
        }
        for a in ["ok", "caution", "danger"] {
            let k = MLNCircleStyleLayer(identifier: "own-kp-\(a)", source: own)
            k.predicate = NSPredicate(format: "kind == 'kp' AND alert == %@", a)
            k.circleRadius = NSExpression(forConstantValue: a == "danger" ? 9 : (a == "caution" ? 6.5 : 4))   // 大小也区分级别
            k.circleStrokeWidth = NSExpression(forConstantValue: a == "danger" ? 3 : 1.5)
            style.addLayer(k)
        }
        let dot = MLNCircleStyleLayer(identifier: "own-dot", source: own)
        dot.predicate = NSPredicate(format: "kind == 'pos'")
        dot.circleRadius = NSExpression(forConstantValue: 5)
        dot.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
        style.addLayer(dot)
        styleReady = true
        applyTheme()
        applyCharts()
        applyTiles()
        applyWeather()
        onRegionChange?(mapView.visibleCoordinateBounds)
    }

    func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) { updateChartHint(); onRegionChange?(mapView.visibleCoordinateBounds) }

    // MARK: S-57

    private struct ChartColors { let dry, shallow, deep, land, edge, contour, safeContour, coast, soundShallow, soundDeep, danger: UIColor }
    private func chartColors() -> ChartColors {
        func c(_ h: UInt32) -> UIColor { UIColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        switch theme {
        case .day: return ChartColors(dry: c(0xD3E0A8), shallow: c(0x9EC5E6), deep: c(0xEAF2F8), land: c(0xE4D9B0), edge: c(0x8AA6BF), contour: c(0x6B8CAE), safeContour: c(0x12335C), coast: c(0x5A4A30), soundShallow: c(0x12335C), soundDeep: c(0x7C8A96), danger: c(0xB5179E))
        case .dusk: return ChartColors(dry: c(0x4A5230), shallow: c(0x24425E), deep: c(0x1B2A38), land: c(0x3A362C), edge: c(0x3E5A74), contour: c(0x5A7A98), safeContour: c(0x9CC3FF), coast: c(0xA89878), soundShallow: c(0x9CC3FF), soundDeep: c(0x6B7580), danger: c(0xD060C0))
        case .night: return ChartColors(dry: c(0x2A1208), shallow: c(0x2A0808), deep: c(0x120000), land: c(0x3A0A0A), edge: c(0x501010), contour: c(0x7A1C1C), safeContour: c(0xFF5050), coast: c(0xA03030), soundShallow: c(0xFF5050), soundDeep: c(0x7A2020), danger: c(0xFF6A6A))
        }
    }

    /// 重装 / 更新 S-57 图层。图幅集合变化才重建；仅安全水深或主题变化时只改阈值与颜色。
    func applyCharts() {
        guard styleReady, let style = mapView?.style, let store = chartStore else { return }
        let on = store.charts.filter(\.enabled).sorted { ($0.intendedUsage, $0.id) < ($1.intendedUsage, $1.id) }
        let sig = on.map { "\($0.id):\($0.cacheVersion)" }.joined(separator: ",")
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
                func add(_ l: MLNStyleLayer) { l.minimumZoomLevel = max(l.minimumZoomLevel, 0); style.insertLayer(l, below: anchor); chartLayerIDs.append(l.identifier) }
                func fill(_ n: String) -> MLNFillStyleLayer { MLNFillStyleLayer(identifier: "\(sid)-\(n)", source: src) }
                func line(_ n: String) -> MLNLineStyleLayer { MLNLineStyleLayer(identifier: "\(sid)-\(n)", source: src) }
                add(fill("dry")); add(fill("shallow")); add(fill("deep")); add(fill("land"))
                add(line("edge")); add(line("contour")); add(line("safe")); add(line("coast"))
                for b in [0, 10, 12, 14, 16, 18] {
                    let sd = MLNSymbolStyleLayer(identifier: "\(sid)-sound-\(b)", source: src)
                    sd.minimumZoomLevel = Float(b)
                    sd.text = NSExpression(forKeyPath: "label")
                    sd.textFontSize = NSExpression(forConstantValue: 11)
                    sd.textAllowsOverlap = NSExpression(forConstantValue: false)
                    sd.predicate = NSPredicate(format: "class == 'SOUNDG' AND zb == %d", b)
                    add(sd)
                }
                let dg = MLNCircleStyleLayer(identifier: "\(sid)-danger", source: src)
                dg.minimumZoomLevel = 10; dg.circleRadius = NSExpression(forConstantValue: 4); dg.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
                add(dg)
            }
        }
        // 阈值与颜色
        let c = chartColors(), sd = store.safetyDepth, sc = store.safetyContour
        for ch in on {
            let sid = "s57-\(ch.id)"
            func f(_ n: String) -> MLNFillStyleLayer? { style.layer(withIdentifier: "\(sid)-\(n)") as? MLNFillStyleLayer }
            func l(_ n: String) -> MLNLineStyleLayer? { style.layer(withIdentifier: "\(sid)-\(n)") as? MLNLineStyleLayer }
            f("dry")?.predicate = NSPredicate(format: "class == 'DEPARE' AND DRVAL1 < 0"); f("dry")?.fillColor = NSExpression(forConstantValue: c.dry)
            // DRVAL1 缺失按浅侧处理（SPEC）
            f("shallow")?.predicate = NSPredicate(format: "class == 'DEPARE' AND (DRVAL1 == nil OR (DRVAL1 >= 0 AND DRVAL1 < %f))", sd); f("shallow")?.fillColor = NSExpression(forConstantValue: c.shallow)
            f("deep")?.predicate = NSPredicate(format: "class == 'DEPARE' AND DRVAL1 >= %f", sd); f("deep")?.fillColor = NSExpression(forConstantValue: c.deep)
            f("land")?.predicate = NSPredicate(format: "class == 'LNDARE'"); f("land")?.fillColor = NSExpression(forConstantValue: c.land)
            l("edge")?.predicate = NSPredicate(format: "_edge == 1 AND class IN %@", ["DEPARE", "LNDARE"]); l("edge")?.lineColor = NSExpression(forConstantValue: c.edge); l("edge")?.lineWidth = NSExpression(forConstantValue: 0.6)
            let safeV = sc ?? -9999.0
            l("contour")?.predicate = NSPredicate(format: "class == 'DEPCNT' AND (VALDCO != %f)", safeV); l("contour")?.lineColor = NSExpression(forConstantValue: c.contour); l("contour")?.lineWidth = NSExpression(forConstantValue: 0.8)
            l("safe")?.predicate = NSPredicate(format: "class == 'DEPCNT' AND VALDCO == %f", safeV); l("safe")?.lineColor = NSExpression(forConstantValue: c.safeContour); l("safe")?.lineWidth = NSExpression(forConstantValue: 2.2)
            l("coast")?.predicate = NSPredicate(format: "class == 'COALNE'"); l("coast")?.lineColor = NSExpression(forConstantValue: c.coast); l("coast")?.lineWidth = NSExpression(forConstantValue: 1.2)
            for b in [0, 10, 12, 14, 16, 18] {
                let s = style.layer(withIdentifier: "\(sid)-sound-\(b)") as? MLNSymbolStyleLayer
                s?.textColor = NSExpression(format: "TERNARY(depth < %f, %@, %@)", sd, c.soundShallow, c.soundDeep)
                s?.textFontNames = NSExpression(forConstantValue: [baseStyle == .offline ? "NotoSans-Regular" : "Noto Sans Regular"])
                s?.textHaloColor = NSExpression(forConstantValue: c.deep.withAlphaComponent(0.85)); s?.textHaloWidth = NSExpression(forConstantValue: 1.2)
            }
            let dg = style.layer(withIdentifier: "\(sid)-danger") as? MLNCircleStyleLayer
            dg?.predicate = NSPredicate(format: "class IN %@", ["OBSTRN", "WRECKS", "UWTROC"])
            dg?.circleColor = NSExpression(forConstantValue: UIColor.clear); dg?.circleStrokeColor = NSExpression(forConstantValue: c.danger)
        }
        updateChartHint()
    }

    private func updateChartHint() {
        guard let m = mapView, let store = chartStore else { chartHint?(nil); return }
        let ctr = m.centerCoordinate
        let here = store.charts.filter { $0.enabled && $0.bbox.count == 4 && ctr.longitude >= $0.bbox[0] && ctr.longitude <= $0.bbox[2] && ctr.latitude >= $0.bbox[1] && ctr.latitude <= $0.bbox[3] }
        guard let top = here.max(by: { $0.intendedUsage < $1.intendedUsage }) else { chartHint?(nil); return }
        var parts: [String] = []
        let den = ChartStore.displayScale(zoom: m.zoomLevel, lat: ctr.latitude)
        if top.compilationScale > 0, den < Double(top.compilationScale) { parts.append(String(format: "超比例尺（图 1:%d，当前约 1:%.0f）", top.compilationScale, den)) }
        for c in here where c.hasUnappliedUpdates { parts.append("\(c.id) 未更新（EDTN \(c.edition) UPDN \(c.update) ISDT \(c.issueDate)，含 \(c.updateFiles.count) 个未应用的更新文件）") }
        chartHint?(parts.isEmpty ? nil : parts.joined(separator: "；"))
    }

    func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
        MapTilerVectorStyle.cleanup()
        guard baseStyle != .offline else { return }
        styleFailed?("在线样式加载失败，已退回离线底图：\(error.localizedDescription)")
    }

    func setTileLayers(_ l: [(spec: TileSourceSpec, tiles: ResolvedTiles)]) { pendingTiles = l; applyTiles() }

    /// 在陆地之上、本船 / AIS 之下重装全部栅格图层（顺序 = 数组顺序，自下而上）。
    private func applyTiles() {
        guard styleReady, let style = mapView?.style else { return }
        for id in tileLayerIDs {
            if let l = style.layer(withIdentifier: "tile-\(id)") { style.removeLayer(l) }
            if let src = style.source(withIdentifier: "tile-\(id)") { style.removeSource(src) }
        }
        tileLayerIDs = []
        var below: MLNStyleLayer? = style.layer(withIdentifier: anchorID)
        for (spec, resolved) in pendingTiles {
            var tiles = resolved
            if spec.projection != .webMercator {
                // 3395 / 4326：经本地拦截层重采样为 3857 再交给 MapLibre
                TileInterceptor.register(id: spec.id, .init(urls: resolved.urls, tms: resolved.tms, projection: spec.projection,
                                                            tileSize: spec.tileSize, userAgent: spec.userAgent ?? NaviUserAgent.value,
                                                            referer: spec.referer))
                tiles = ResolvedTiles(urls: [TileInterceptor.template(id: spec.id)], tms: false)
            }
            let opts: [MLNTileSourceOption: Any] = [
                .tileSize: spec.tileSize, .minimumZoomLevel: spec.minZoom, .maximumZoomLevel: spec.maxZoom,
                .tileCoordinateSystem: (tiles.tms ? MLNTileCoordinateSystem.TMS : .XYZ).rawValue,
            ]
            let src = MLNRasterTileSource(identifier: "tile-\(spec.id)", tileURLTemplates: tiles.urls, options: opts)
            style.addSource(src)
            let layer = MLNRasterStyleLayer(identifier: "tile-\(spec.id)", source: src)
            layer.rasterOpacity = NSExpression(forConstantValue: spec.opacity)
            if let b = below { style.insertLayer(layer, above: b) } else { style.addLayer(layer) }
            below = layer
            tileLayerIDs.append(spec.id)
        }
        applyTheme()
    }

    var centerAndZoom: (lat: Double, lon: Double, zoom: Int)? {
        guard let m = mapView else { return nil }
        return (m.centerCoordinate.latitude, m.centerCoordinate.longitude, Int(m.zoomLevel.rounded()))
    }

    /// 缩放到图幅范围。
    func fit(bbox b: [Double]) {
        guard b.count == 4 else { return }
        mapView?.setVisibleCoordinateBounds(MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: b[1], longitude: b[0]), ne: CLLocationCoordinate2D(latitude: b[3], longitude: b[2])),
                                            edgePadding: UIEdgeInsets(top: 60, left: 60, bottom: 60, right: 60), animated: true, completionHandler: nil)
    }

    private func applyTheme() {
        guard styleReady, let style = mapView?.style else { return }
        defer { applyCharts(); applyWeather() }
        let p = Palette.of(theme)
        if baseStyle == .offline {   // 在线矢量样式保留自身配色（夜间红光模式暂不覆盖，见设置页提示）
            (style.layer(withIdentifier: "background") as? MLNBackgroundStyleLayer)?.backgroundColor = NSExpression(forConstantValue: p.water)
            for id in ["land", "land10"] { (style.layer(withIdentifier: id) as? MLNFillStyleLayer)?.fillColor = NSExpression(forConstantValue: p.land) }
        }
        let fill = (style.layer(withIdentifier: "own-hull") as? MLNFillStyleLayer)
        fill?.fillColor = NSExpression(forConstantValue: p.own); fill?.fillOpacity = NSExpression(forConstantValue: 0.35)
        (style.layer(withIdentifier: "own-hull-line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.ownLine)
        for kind in ["heading", "cog"] {
            for (tr, col) in [("steady", p.ownLine), ("port", p.danger), ("starboard", p.safe)] {
                for st in [0, 1] { (style.layer(withIdentifier: "own-\(kind)-\(tr)-\(st)") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: col) }
            }
        }
        for (side, col) in [("steady", p.ownLine), ("port", p.danger), ("starboard", p.safe)] {
            (style.layer(withIdentifier: "own-vec-\(side)") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: col)
        }
        for pt in ["bow", "mid", "stern"] {
            let d = style.layer(withIdentifier: "own-vdot-\(pt)") as? MLNCircleStyleLayer
            d?.circleColor = NSExpression(forConstantValue: p.ownLine); d?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        }
        (style.layer(withIdentifier: "own-pred") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.prediction)
        let dot = style.layer(withIdentifier: "own-dot") as? MLNCircleStyleLayer
        dot?.circleColor = NSExpression(forConstantValue: p.own); dot?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        for l in [RiskLevel.danger, .caution, .safe, .receding] {
            style.setImage(Self.triangle(level: l, color: p.color(l), outline: p.water), forName: "tri-\(Self.name(l))")
        }
        let dim: (Double, Double) = { switch theme { case .day: (1, 0); case .dusk: (0.5, -0.3); case .night: (0.22, -1) } }()
        for id in tileLayerIDs {
            let r = style.layer(withIdentifier: "tile-\(id)") as? MLNRasterStyleLayer
            r?.maximumRasterBrightness = NSExpression(forConstantValue: dim.0)
            r?.rasterSaturation = NSExpression(forConstantValue: dim.1)
        }
        let routeColor = p.own
        (style.layer(withIdentifier: "track-line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.prediction)
        (style.layer(withIdentifier: "route-line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: routeColor)
        (style.layer(withIdentifier: "route-wp") as? MLNCircleStyleLayer)?.circleColor = NSExpression(forConstantValue: routeColor)
        (style.layer(withIdentifier: "route-wp") as? MLNCircleStyleLayer)?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        let berthColor = p.caution
        let bl = style.layer(withIdentifier: "berth-line") as? MLNLineStyleLayer
        bl?.lineColor = NSExpression(forConstantValue: berthColor)
        bl?.lineDashPattern = nil
        (style.layer(withIdentifier: "berth-draft") as? MLNCircleStyleLayer)?.circleColor = NSExpression(forConstantValue: berthColor)
        (style.layer(withIdentifier: "berth-draft") as? MLNCircleStyleLayer)?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        (style.layer(withIdentifier: "own-predhull") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.prediction)
        for (a, col) in [("ok", p.safe), ("caution", p.caution), ("danger", p.danger)] {
            let k = style.layer(withIdentifier: "own-kp-\(a)") as? MLNCircleStyleLayer
            k?.circleColor = NSExpression(forConstantValue: col); k?.circleStrokeColor = NSExpression(forConstantValue: p.water)
        }
        (style.layer(withIdentifier: "ais-vec-danger") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.danger)
        (style.layer(withIdentifier: "ais-vec-caution") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.caution)
    }

    nonisolated static func name(_ l: RiskLevel) -> String {
        switch l { case .danger: "danger"; case .caution: "caution"; case .safe: "safe"; case .receding: "receding" }
    }

    /// AIS 目标图标：**形状随风险级别变化**，不单靠颜色（红光单色下仍可分辨）。
    /// 危险 = 实心三角 + 外围实线圈；注意 = 实心三角 + 外围虚线圈；安全 = 实心三角；远离 = 空心小三角。
    static func triangle(level: RiskLevel, color: UIColor, outline: UIColor) -> UIImage {
        let size = CGSize(width: 40, height: 40)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let c = CGPoint(x: 20, y: 20)
            let k: CGFloat = level == .receding ? 0.85 : 1.0
            func tri() -> UIBezierPath {
                let path = UIBezierPath()
                func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + (x - 9) * k, y: c.y + (y - 11) * k) }
                path.move(to: pt(9, 1)); path.addLine(to: pt(17, 21)); path.addLine(to: pt(9, 16.5)); path.addLine(to: pt(1, 21)); path.close()
                return path
            }
            switch level {
            case .danger, .caution:
                let ring = UIBezierPath(arcCenter: c, radius: 17, startAngle: 0, endAngle: .pi * 2, clockwise: true)
                outline.setStroke(); ring.lineWidth = level == .danger ? 6 : 5; ring.stroke()   // 底衬，保证在任何底图上可见
                color.setStroke(); ring.lineWidth = level == .danger ? 3.5 : 2.5
                if level == .caution { ring.setLineDash([5, 4], count: 2, phase: 0) }
                ring.stroke()
                let t = tri(); color.setFill(); t.fill(); outline.setStroke(); t.lineWidth = 1; t.stroke()
            case .safe:
                let t = tri(); color.setFill(); t.fill(); outline.setStroke(); t.lineWidth = 1; t.stroke()
            case .receding:
                let t = tri(); outline.setStroke(); t.lineWidth = 4; t.stroke(); color.setStroke(); t.lineWidth = 2; t.stroke()   // 空心
            }
        }
    }

    // MARK: 定时写入

    private var lastCenter: CLLocationCoordinate2D?
    private var trend = TrendTracker()
    private var vecCache: [ShipVector]?
    private var scaleCache: (tick: Int, value: VectorScale) = (-100, .standard)

    /// 助泊矢量放大档位（设置页 `berthVectorScale`）；每秒读一次。
    private func vectorScale() -> VectorScale {
        if tickCount - scaleCache.tick >= 10 {
            scaleCache = (tickCount, VectorScale(rawValue: UserDefaults.standard.string(forKey: "berthVectorScale") ?? "") ?? .standard)
        }
        return scaleCache.value
    }

    private func tick() {
        guard styleReady, let model, let map = mapView else { return }
        tickCount += 1
        let berth = model.berthMode
        let ownEvery = berth ? 1 : 5          // 10 Hz / 2 Hz
        let aisEvery = 5                      // 2 Hz
        let doOwn = tickCount % ownEvery == 0
        let doAIS = tickCount % aisEvery == 0
        guard doOwn || doAIS else { return }
        let frame = model.mapFrame(includeTargets: doAIS)
        if doOwn { writeOwn(frame, map: map) }
        if doAIS { writeAIS(frame); writeBerthLines(); writeRoute(); writeTrack() }
    }

    private func writeOwn(_ f: MapFrame, map: MLNMapView) {
        guard let o = f.ownMotion, let hdgReading = f.snapshot.heading else {
            // 无艏向：只画位置点
            if let pos = f.snapshot.position?.value {
                let pt = MLNPointFeature(); pt.coordinate = CLLocationCoordinate2D(latitude: pos.latitude, longitude: pos.longitude)
                pt.attributes = ["kind": "pos"]
                ownSource?.shape = pt
                follow(pos.latitude, pos.longitude, heading: nil, map: map)
            } else { ownSource?.shape = nil }
            return
        }
        let hdg = hdgReading.value
        let frame = LocalFrame(lat0: o.lat, lon0: o.lon)
        var feats: [MLNShape & MLNFeature] = []
        func ll(_ v: Vec2) -> CLLocationCoordinate2D { let p = frame.toLatLon(v); return CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon) }
        func line(_ pts: [Vec2], kind: String) -> MLNPolylineFeature {
            var c = pts.map(ll); let l = MLNPolylineFeature(coordinates: &c, count: UInt(c.count)); l.attributes = ["kind": kind]; return l
        }
        let pt = MLNPointFeature(); pt.coordinate = CLLocationCoordinate2D(latitude: o.lat, longitude: o.lon); pt.attributes = ["kind": "pos"]
        feats.append(pt)
        if let dims = o.dims {
            var ring = ShipGeometry.hull(ref: Vec2(0, 0), headingDeg: hdg, dims: dims).map(ll)
            let poly = MLNPolygonFeature(coordinates: &ring, count: UInt(ring.count)); poly.attributes = ["kind": "hull"]
            feats.append(poly)
        }
        let h = hdg * .pi / 180
        let sog = o.sogKnots
        var rot = 0.0, rotFast = false
        var rotKnown: Double?
        if let r = f.snapshot.rot?.value {
            switch r { case .degPerMin(let v): rot = v; rotKnown = v; case .fastTurn: rotFast = true }
        }
        let berthNow = model?.berthMode == true
        let tr = trend.update(sogKnots: sog, cogDeg: o.cogDeg, headingDeg: hdg, rotDegPerMin: rotKnown)
        let trName = tr.side.rawValue, stFlag = tr.strong ? 1 : 0
        func tline(_ pts: [Vec2], kind: String) -> MLNPolylineFeature {
            let l = line(pts, kind: kind); l.attributes = ["kind": kind, "tr": trName, "st": stFlag]; return l
        }
        // 趋势方向的单侧倒钩（线端箭头）：左 / 右各一侧，红光单色下靠它区分
        func barb(_ end: Vec2, dir: Vec2, len: Double, kind: String) -> MLNPolylineFeature? {
            guard tr.side != .steady, dir.length > 1e-9 else { return nil }
            let d = Vec2(dir.e / dir.length, dir.n / dir.length)
            let sgn = tr.side == .starboard ? 1.0 : -1.0
            let a = 150.0 * .pi / 180 * sgn
            let back = Vec2(d.e * cos(a) - d.n * sin(a), d.e * sin(a) + d.n * cos(a))
            return tline([end, end + back * len], kind: kind)
        }
        // 线长：航行模式 = SOG × 360 s；助泊模式 = 速度 × 船长 / V_ref（放大，仍与速度成正比），单条封顶 2 倍船长
        let sogMps = sog * Units.mpsPerKnot
        let shipLen = o.dims?.length ?? 0
        let scale = vectorScale()
        var trackLen: Double? = sogMps * 360
        if berthNow, shipLen > 0 { trackLen = ShipVectors.length(speed: sogMps, shipLength: shipLen, scale: scale) }
        let stub = shipLen > 0 ? shipLen : 100.0                  // 低速时艏向线只作朝向指示
        let headLen = trackLen.map { sog >= 0.15 || berthNow ? max($0, stub) : stub } ?? stub
        let hd = Vec2(sin(h), cos(h))
        feats.append(tline([Vec2(0, 0), hd * headLen], kind: "heading"))
        if let b = barb(hd * headLen, dir: hd * -1, len: max(headLen * 0.1, 8), kind: "heading") { feats.append(b) }
        if sog >= 0.15 || abs(rot) >= 2 || (berthNow && trackLen != nil) {
            let c = o.cogDeg
            if let L = trackLen, L > 0, sogMps > 1e-6 {
                let cr = c * .pi / 180
                let cd = Vec2(sin(cr), cos(cr))
                feats.append(tline([Vec2(0, 0), cd * L], kind: "cog"))
                if let b = barb(cd * L, dir: cd * -1, len: max(L * 0.1, 8), kind: "cog") { feats.append(b) }
            }
            if !rotFast, abs(rot) >= 2, Prediction.isVisible(sogKnots: sog, rotDegPerMin: rot) {
                feats.append(line(Prediction.arc(sogKnots: sog, cogDeg: c, rotDegPerMin: rot), kind: "pred"))
            }
        }
        // 助泊：有旋转趋势时画首 / 中 / 尾速度矢量；速度值每 1 s 刷新一次，起点跟随船体每帧更新
        if berthNow, let dims = o.dims, tr.fromTurn, shipLen > 0 {
            let fresh = ShipVectors.compute(sogKnots: sog, cogDeg: o.cogDeg, headingDeg: hdg, rotDegPerMin: rot, dims: dims)
            if vecCache == nil || tickCount % 10 == 0 { vecCache = fresh }
            if let cache = vecCache, cache.count == fresh.count {
                for (cur, old) in zip(fresh, cache) {
                    let sp = old.speed
                    let dot = MLNPointFeature(); dot.coordinate = ll(cur.origin)
                    dot.attributes = ["kind": "vdot", "pt": cur.point.rawValue]
                    feats.append(dot)
                    guard let L = ShipVectors.length(speed: sp, shipLength: shipLen, scale: scale) else { continue }
                    let d = Vec2(old.velocity.e / sp, old.velocity.n / sp)
                    let end = cur.origin + d * L
                    var c1 = [ll(cur.origin), ll(end)]
                    let main = MLNPolylineFeature(coordinates: &c1, count: 2); main.attributes = ["kind": "vec", "side": old.side.rawValue]
                    feats.append(main)
                    let bl = min(max(L * 0.22, 5), 40)
                    for sgn in [-1.0, 1.0] {   // 两侧倒钩 = 箭头
                        let a = 150.0 * .pi / 180 * sgn
                        let back = Vec2(d.e * cos(a) - d.n * sin(a), d.e * sin(a) + d.n * cos(a))
                        var cb = [ll(end), ll(end + back * bl)]
                        let bf = MLNPolylineFeature(coordinates: &cb, count: 2); bf.attributes = ["kind": "vec", "side": old.side.rawValue]
                        feats.append(bf)
                    }
                }
            }
        } else { vecCache = nil }
        if model?.berthMode == true, let m = model, let bi = m.berthInput().input,
           let ln = berthStore?.active(near: bi.lat, lon: bi.lon), let res = Berthing.evaluate(bi, line: ln) {
            for k in res.points {
                let kp = MLNPointFeature(); kp.coordinate = ll(k.position)
                let a = Berthing.pointAlert(k)
                kp.attributes = ["kind": "kp", "alert": a == .danger ? "danger" : (a == .caution ? "caution" : "ok")]
                feats.append(kp)
            }
            if res.degradation != .fastTurn, bi.sogKnots >= 0.05 || abs(f.snapshot.rot.flatMap { if case .degPerMin(let d) = $0.value { d } else { nil } } ?? 0) >= 2 {
                var ring = Berthing.predictHull(bi, after: 60).map(ll); ring.append(ring[0])
                let pl = MLNPolylineFeature(coordinates: &ring, count: UInt(ring.count)); pl.attributes = ["kind": "predhull"]
                feats.append(pl)
            }
        }
        ownSource?.shape = MLNShapeCollectionFeature(shapes: feats)
        follow(o.lat, o.lon, heading: hdg, map: map)
    }

    private func follow(_ lat: Double, _ lon: Double, heading: Double?, map: MLNMapView) {
        guard follow else { return }
        let c = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        if map.centerCoordinate.latitude != c.latitude || map.centerCoordinate.longitude != c.longitude { map.setCenter(c, animated: false) }
        let dir = (orientation == .headUp ? (heading ?? 0) : 0)
        if abs(map.direction - dir) > 0.5 { map.setDirection(dir, animated: false) }
    }

    private func writeTrack() {
        guard let t = trackLog, t.revision != trackRev else { return }
        trackRev = t.revision
        guard t.points.count >= 2 else { trackSource?.shape = nil; return }
        var c = t.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        trackSource?.shape = MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
    }

    // MARK: 天气图层（图标整张绘制，不依赖字形）

    func setWeather(points: [WxPoint], kinds: (wind: Bool, pressure: Bool, waves: Bool, currents: Bool), show: Bool) {
        wxPoints = show ? points : []; wxKinds = kinds
        applyWeather()
    }

    private func applyWeather() {
        guard styleReady, let style = mapView?.style else { return }
        wxImages.forEach { style.removeImage(forName: $0) }
        wxImages = []
        let p = Palette.of(theme)
        var feats: [MLNPointFeature] = []
        func add(_ pt: WxPoint, _ kind: String, _ img: UIImage, _ i: Int) {
            let name = "wx-\(kind)-\(i)"
            style.setImage(img, forName: name); wxImages.append(name)
            let f = MLNPointFeature(); f.coordinate = CLLocationCoordinate2D(latitude: pt.lat, longitude: pt.lon)
            f.attributes = ["kind": kind, "icon": name]; feats.append(f)
        }
        for (i, pt) in wxPoints.enumerated() {
            if wxKinds.wind, let v = pt.windKn, let from = pt.windFrom { add(pt, "wind", WxIcon.arrow(String(format: "%.0f", v), toward: from + 180, color: p.own, halo: p.water), i) }
            if wxKinds.pressure, let v = pt.pressure { add(pt, "pressure", WxIcon.label(String(format: "%.0f", v), color: p.own, halo: p.water), i) }
            if wxKinds.waves, let v = pt.waveM, let from = pt.waveFrom { add(pt, "waves", WxIcon.arrow(String(format: "%.1fm", v), toward: from + 180, color: p.safe, halo: p.water), i) }
            if wxKinds.currents, let v = pt.curKn, let to = pt.curTo { add(pt, "current", WxIcon.arrow(String(format: "%.1fk", v), toward: to, color: p.caution, halo: p.water), i) }
        }
        wxSource?.shape = MLNShapeCollectionFeature(shapes: feats)
    }

    private func writeRoute() {
        guard let r = routeStore?.active else { routeSource?.shape = nil; return }
        var feats: [MLNShape & MLNFeature] = []
        var c = r.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        let pl = MLNPolylineFeature(coordinates: &c, count: UInt(c.count)); pl.attributes = ["kind": "line"]; feats.append(pl)
        for p in c { let pt = MLNPointFeature(); pt.coordinate = p; pt.attributes = ["kind": "wp"]; feats.append(pt) }
        routeSource?.shape = MLNShapeCollectionFeature(shapes: feats)
    }

    private func writeBerthLines() {
        guard let st = berthStore else { return }
        var feats: [MLNShape & MLNFeature] = []
        for l in st.lines {
            var c = l.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            let pl = MLNPolylineFeature(coordinates: &c, count: UInt(c.count)); pl.attributes = ["kind": l.kind.rawValue, "id": l.id]
            feats.append(pl)
        }
        if st.drawing, !st.draft.isEmpty {
            var c = st.draft.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            if c.count >= 2 { let pl = MLNPolylineFeature(coordinates: &c, count: UInt(c.count)); pl.attributes = ["kind": "draft"]; feats.append(pl) }
            for p in c { let pt = MLNPointFeature(); pt.coordinate = p; pt.attributes = ["kind": "draftpt"]; feats.append(pt) }
        }
        berthSource?.shape = MLNShapeCollectionFeature(shapes: feats)
    }

    private func writeAIS(_ f: MapFrame) {
        var pts: [MLNShape & MLNFeature] = []
        var vecs: [MLNShape & MLNFeature] = []
        for r in f.rows where r.ageSeconds < 600 {
            let lvl = r.assessment?.level ?? .receding
            let f1 = MLNPointFeature()
            f1.coordinate = CLLocationCoordinate2D(latitude: r.lat, longitude: r.lon)
            let rot = r.target.headingDeg ?? (((r.target.sogKnots ?? 0) >= 1) ? r.target.cogDeg : nil) ?? 0
            f1.attributes = ["icon": "tri-\(Self.name(lvl))", "rot": rot, "mmsi": r.target.mmsi]
            pts.append(f1)
            if lvl >= .caution, let sog = r.target.sogKnots, sog >= 0.5, let cog = r.target.cogDeg {
                let fr = LocalFrame(lat0: r.lat, lon0: r.lon)
                let end = fr.toLatLon(Prediction.arc(sogKnots: sog, cogDeg: cog, rotDegPerMin: 0, horizon: 360, step: 360)[1])
                var c = [CLLocationCoordinate2D(latitude: r.lat, longitude: r.lon), CLLocationCoordinate2D(latitude: end.lat, longitude: end.lon)]
                let l = MLNPolylineFeature(coordinates: &c, count: 2)
                l.attributes = ["level": Self.name(lvl)]
                vecs.append(l)
            }
        }
        aisSource?.shape = MLNShapeCollectionFeature(shapes: pts)
        aisVecSource?.shape = MLNShapeCollectionFeature(shapes: vecs)
    }
}
