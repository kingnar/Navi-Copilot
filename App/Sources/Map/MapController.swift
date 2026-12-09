import UIKit
import SwiftUI
import NaviCore
import S57Kit
@preconcurrency import MapLibre

enum OrientationMode: String, CaseIterable, Identifiable {
    case north, headUp
    var id: String { rawValue }
    var title: String { self == .north ? "北向上" : "艏向上" }
}

/// 地图控制器：自管图层协调（S57 / AIS / NavTools / OwnShip），按层节流写入（靠泊 10 Hz、其余 2 Hz；热降帧保护）。
@MainActor
final class MapController: NSObject, @preconcurrency MLNMapViewDelegate {
    weak var model: ConnectionModel?
    private(set) var mapView: MLNMapView?
    private let ownLayer = OwnShipLayer()
    private let s57Layer = S57MapLayer()
    private let aisLayer = AISMapLayer()
    private let navLayer = NavToolsLayer()

    var display: DisplayPrefs?
    var onOwnInfo: ((OwnShipDisplayInfo) -> Void)? { didSet { ownLayer.onInfo = onOwnInfo } }
    var onPickS57: (([PickedS57Feature]) -> Void)?
    var onCursorTap: ((CLLocationCoordinate2D) -> Void)?

    private var timer: Timer?
    private var tapRecognizer: UITapGestureRecognizer?
    private var tickCount = 0
    private var styleReady = false
    private var pendingTiles: [(spec: TileSourceSpec, tiles: ResolvedTiles, isBase: Bool)] = []
    private var tileLayerIDs: [String] = []
    private var savedCamera: (center: CLLocationCoordinate2D, zoom: Double, direction: Double)?
    private var thermalObserver: NSObjectProtocol?
    private var isThermalThrottled = false

    var theme: ThemeMode = .day { didSet { if oldValue != theme { applyTheme() } } }
    var orientation: OrientationMode = .north
    var selection = StyleSelection() {
        didSet {
            guard oldValue != selection, mapView != nil else { return }
            if oldValue.loadID == selection.loadID { applyOWVisibility(); return }
            loadStyle()
        }
    }
    var baseStyle: BaseStyle { selection.base }
    private var styleTask: Task<Void, Never>?

    var styleFailed: ((String) -> Void)?
    private var anchorID = "background"
    var berthStore: BerthStore?
    var routeStore: RouteStore?
    var chartStore: ChartStore? { didSet { applyCharts() } }
    var chartHint: ((String?) -> Void)?

    private var wxSource: MLNShapeSource?
    private var wxImages: [String] = []
    private var wxPoints: [WxPoint] = []
    private var wxKinds: (wind: Bool, pressure: Bool, waves: Bool, currents: Bool) = (false, false, false, false)
    private var trackSource: MLNShapeSource?
    private var trackRev = -1
    private var lastTrackStyle: TrackStyle?
    var trackLog: TrackLog?
    var onRegionChange: ((MLNCoordinateBounds) -> Void)?
    var onMapTap: ((CLLocationCoordinate2D) -> Void)?
    var eblPickMode = false

    var ownPosition: GeoPoint? {
        guard let pr = model?.snapshot.position, pr.fresh else { return nil }   // 过期位置不参与 EBL / 图幅门禁（审核 N-64）
        let p = pr.value
        return GeoPoint(lat: p.latitude, lon: p.longitude)
    }
    var follow = true
    /// 地图主动关闭跟随（定位到别处）时通知设置层，保证「跟随」只有 AppSettings.follow 一个状态源（审核 N-63）。
    var onFollowDisabled: (() -> Void)?
    private func disableFollow() { follow = false; onFollowDisabled?() }
    var frameLog: ((Double) -> Void)?

    private var link: CADisplayLink?
    private var frames = 0
    private var fpsStart = CACurrentMediaTime()

    func attach(_ map: MLNMapView) {
        detach()   // 重建地图（如 iPad 分栏切换）时先作废旧的 Timer / DisplayLink / 手势，避免节拍翻倍（审核 N-58）
        mapView = map
        map.delegate = self
        if let cam = savedCamera {
            map.setCenter(cam.center, zoomLevel: cam.zoom, direction: cam.direction, animated: false)
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        map.addGestureRecognizer(tap)
        tapRecognizer = tap
        if selection.base != .offline { loadStyle() }
        applyThermalBudget()
        thermalObserver = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.applyThermalBudget() }
        }
        timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer!, forMode: .common)
        link = CADisplayLink(target: self, selector: #selector(onFrame))
        link?.add(to: .main, forMode: .common)
    }

    func detach() {
        if let m = mapView {
            savedCamera = (m.centerCoordinate, m.zoomLevel, m.direction)
        }
        styleTask?.cancel(); styleTask = nil
        timer?.invalidate(); timer = nil
        link?.invalidate(); link = nil
        if let o = thermalObserver { NotificationCenter.default.removeObserver(o); thermalObserver = nil }
        if let t = tapRecognizer { t.view?.removeGestureRecognizer(t); tapRecognizer = nil }
        mapView?.delegate = nil
        mapView = nil
        styleReady = false
    }

    /// 仅当被拆除的就是当前绑定的地图时才 detach（新地图先 attach、旧地图后 dismantle 时不能误拆新的）。
    func detach(ifCurrent map: MLNMapView) {
        if mapView === map { detach() }
    }

    private func applyThermalBudget() {
        let state = ProcessInfo.processInfo.thermalState
        isThermalThrottled = (state == .serious || state == .critical)
        mapView?.preferredFramesPerSecond = .init(rawValue: isThermalThrottled ? 15 : 30)
    }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        guard let map = mapView else { return }
        let pt = g.location(in: map)
        let coord = map.convert(pt, toCoordinateFrom: map)
        if berthStore?.drawing == true {
            onMapTap?(coord)
            return
        }
        if eblPickMode {
            eblPickMode = false
            model?.eblTarget = (coord.latitude, coord.longitude)
            navLayer.writeTools(model: model)
            return
        }
        onCursorTap?(coord)
        let picked = s57Layer.pickFeatures(at: pt, in: map)
        if !picked.isEmpty {
            onPickS57?(picked)
        }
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
                let u = (try? await OpenWatersStyle.build(from: remote)) ?? remote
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

    /// 扇形灯弧图按名字即时绘制并登记，主题切换时由 `S57MapLayer` 清掉重来。
    func mapView(_ mapView: MLNMapView, didFailToLoadImage imageName: String) -> UIImage? {
        if S52Symbols.isSector(imageName) {
            s57Layer.noteSectorImage(imageName)
            return S52Symbols.sectorImage(named: imageName, theme: theme)
        }
        if S52Symbols.isSounding(imageName) {
            s57Layer.noteSectorImage(imageName)
            return S52Symbols.soundingImage(named: imageName, theme: theme)
        }
        if S52HpglImages.isHpgl(imageName) {
            s57Layer.noteSectorImage(imageName)
            return S52HpglImages.image(named: imageName, theme: theme)
        }
        return nil
    }

    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        MapTilerVectorStyle.cleanup()
        if baseStyle == .openWaters {
            for id in StyleSelection.seascapeLayerIDs { style.layer(withIdentifier: id)?.isVisible = !selection.hideSeascapeLayers }
        }
        if baseStyle == .offline, let bg = style.layer(withIdentifier: "background"),
           let u50 = Bundle.main.url(forResource: "land50", withExtension: "geojson", subdirectory: "style/basemap"),
           let u10 = Bundle.main.url(forResource: "land10_cn", withExtension: "geojson", subdirectory: "style/basemap") {
            let s50 = MLNShapeSource(identifier: "land50", url: u50, options: nil)
            let s10 = MLNShapeSource(identifier: "land10", url: u10, options: nil)
            style.addSource(s50); style.addSource(s10)
            let l50 = MLNFillStyleLayer(identifier: "land", source: s50); style.insertLayer(l50, above: bg)
            let l10 = MLNFillStyleLayer(identifier: "land10", source: s10); l10.minimumZoomLevel = 6; style.insertLayer(l10, above: l50)
        }
        #if DEBUG
        if let c = UserDefaults.standard.string(forKey: "debugCamera")?.split(separator: ",").compactMap({ Double($0) }), c.count == 3 {
            disableFollow()
            mapView.setCenter(CLLocationCoordinate2D(latitude: c[0], longitude: c[1]), zoomLevel: c[2], animated: false)
        }
        #endif
        anchorID = style.layers.last?.identifier ?? "background"
        s57Layer.resetSignature()
        let rba = MLNBackgroundStyleLayer(identifier: "raster-base-anchor")
        rba.backgroundOpacity = NSExpression(forConstantValue: 0)
        if let a = style.layer(withIdentifier: anchorID) { style.insertLayer(rba, above: a) } else { style.addLayer(rba) }
        let ca = MLNBackgroundStyleLayer(identifier: "s57-anchor")
        ca.backgroundOpacity = NSExpression(forConstantValue: 0)
        style.insertLayer(ca, above: rba)
        anchorID = "s57-anchor"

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
        style.addSource(trk); trackSource = trk; trackRev = -1; lastTrackStyle = nil
        let tl = MLNLineStyleLayer(identifier: "track-line", source: trk)
        tl.predicate = NSPredicate(format: "kind == 'seg'"); tl.lineWidth = NSExpression(forConstantValue: 2.2)
        tl.lineCap = NSExpression(forConstantValue: "round"); tl.lineOpacity = NSExpression(forKeyPath: "alpha"); style.addLayer(tl)
        let td = MLNCircleStyleLayer(identifier: "track-dot", source: trk)
        td.predicate = NSPredicate(format: "kind == 'dot'"); td.circleRadius = NSExpression(forConstantValue: 3.0)
        td.circleOpacity = NSExpression(forKeyPath: "alpha"); style.addLayer(td)

        navLayer.install(in: style)
        aisLayer.install(in: style)
        ownLayer.install(in: style)
        styleReady = true
        applyTheme()
        applyCharts()
        applyTiles()
        applyWeather()
        onRegionChange?(mapView.visibleCoordinateBounds)
    }

    func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
        savedCamera = (mapView.centerCoordinate, mapView.zoomLevel, mapView.direction)
        let zb = S57MapLayer.bucket(forZoom: mapView.zoomLevel)
        if zb != s57Layer.zoomBucket, let style = mapView.style {
            s57Layer.zoomBucket = zb      // SCAMIN 桶变化：重设图层谓词
            s57Layer.apply(in: style, store: chartStore, theme: theme, baseStyle: baseStyle)
        }
        updateChartHint()
        onRegionChange?(mapView.visibleCoordinateBounds)
    }

    func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
        MapTilerVectorStyle.cleanup()
        guard baseStyle != .offline else { return }
        styleFailed?("在线样式加载失败，已退回离线底图：\(error.localizedDescription)")
    }

    func applyCharts() {
        guard styleReady, let style = mapView?.style else { return }
        s57Layer.apply(in: style, store: chartStore, theme: theme, baseStyle: baseStyle)
        updateChartHint()
    }

    private func updateChartHint() {
        guard let m = mapView else { chartHint?(nil); return }
        chartHint?(s57Layer.chartHint(for: m, store: chartStore))
    }

    func setTileLayers(_ l: [(spec: TileSourceSpec, tiles: ResolvedTiles, isBase: Bool)]) { pendingTiles = l; applyTiles() }

    private func applyTiles() {
        guard styleReady, let style = mapView?.style else { return }
        for id in tileLayerIDs {
            if let l = style.layer(withIdentifier: "tile-\(id)") { style.removeLayer(l) }
            if let src = style.source(withIdentifier: "tile-\(id)") { style.removeSource(src) }
        }
        tileLayerIDs = []
        var baseAnchor: MLNStyleLayer? = style.layer(withIdentifier: "raster-base-anchor")
        var overlayAnchor: MLNStyleLayer? = style.layer(withIdentifier: anchorID)
        for (spec, resolved, isBase) in pendingTiles {
            var tiles = resolved
            if spec.projection != .webMercator {
                TileInterceptor.register(id: spec.id, .init(urls: resolved.urls, tms: resolved.tms, projection: spec.projection,
                                                            tileSize: spec.tileSize, userAgent: spec.userAgent ?? NaviUserAgent.value, referer: spec.referer))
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
            if isBase {
                if let b = baseAnchor { style.insertLayer(layer, above: b) }
                else if let s57 = style.layer(withIdentifier: anchorID) { style.insertLayer(layer, below: s57) }
                else { style.addLayer(layer) }
                baseAnchor = layer
            } else {
                if let b = overlayAnchor { style.insertLayer(layer, above: b) } else { style.addLayer(layer) }
                overlayAnchor = layer
            }
            tileLayerIDs.append(spec.id)
        }
        applyTheme()
    }

    var centerAndZoom: (lat: Double, lon: Double, zoom: Int)? {
        guard let m = mapView else { return nil }
        return (m.centerCoordinate.latitude, m.centerCoordinate.longitude, Int(m.zoomLevel.rounded()))
    }

    func fit(bbox b: [Double]) {
        guard b.count == 4 else { return }
        mapView?.setVisibleCoordinateBounds(MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: b[1], longitude: b[0]), ne: CLLocationCoordinate2D(latitude: b[3], longitude: b[2])),
                                            edgePadding: UIEdgeInsets(top: 60, left: 60, bottom: 60, right: 60), animated: true, completionHandler: nil)
    }

    func focus(lat: Double, lon: Double, zoom: Double? = nil) {
        disableFollow()
        let z = zoom ?? max(14, mapView?.zoomLevel ?? 14)
        mapView?.setCenter(CLLocationCoordinate2D(latitude: lat, longitude: lon), zoomLevel: z, animated: true)
    }

    /// 本船位置所在的最高用途级别图幅摘要（供 TideSection 校验基准面与 .001+ 未更新门禁）。覆盖按 M_COVR 判定（无 M_COVR 时退回外包框）。
    /// 门禁按**本船位置**判定，平移地图不能绕过；无本船位置时才退回地图中心，
    /// 且此时若中心图幅或任一覆盖中心的图幅含未应用更新，均按「有未应用更新」处理。
    var activeChartDatumNote: (id: String, sdat: Int, hasUnappliedUpdates: Bool)? {
        guard let m = mapView, let store = chartStore else { return nil }
        let ref: (lat: Double, lon: Double)
        if let own = ownPosition { ref = (own.lat, own.lon) }
        else { ref = (m.centerCoordinate.latitude, m.centerCoordinate.longitude) }
        let here = store.charts.filter { $0.enabled && $0.covers(lat: ref.lat, lon: ref.lon) }
        guard let top = here.max(by: { $0.intendedUsage < $1.intendedUsage }) else { return nil }
        // 覆盖该点的任一图幅有未应用更新即拦截，避免低用途级图幅的更新被高用途级掩盖
        if let bad = here.filter(\.hasUnappliedUpdates).max(by: { $0.intendedUsage < $1.intendedUsage }) {
            return (bad.id, bad.soundingDatum, true)   // 提示里点名有未应用更新的那幅
        }
        return (top.id, top.soundingDatum, false)
    }

    private func applyTheme() {
        guard styleReady, let style = mapView?.style else { return }
        defer { applyCharts(); applyWeather() }
        let p = Palette.of(theme)
        if baseStyle == .offline {
            (style.layer(withIdentifier: "background") as? MLNBackgroundStyleLayer)?.backgroundColor = NSExpression(forConstantValue: p.water)
            for id in ["land", "land10"] { (style.layer(withIdentifier: id) as? MLNFillStyleLayer)?.fillColor = NSExpression(forConstantValue: p.land) }
        }
        ownLayer.applyTheme(in: style, palette: p, mode: theme)
        aisLayer.applyTheme(in: style, palette: p)
        navLayer.applyTheme(in: style, palette: p)
        let dim: (Double, Double) = { switch theme { case .day: (1, 0); case .dusk: (0.5, -0.3); case .night: (0.22, -1) } }()
        for id in tileLayerIDs {
            let r = style.layer(withIdentifier: "tile-\(id)") as? MLNRasterStyleLayer
            r?.maximumRasterBrightness = NSExpression(forConstantValue: dim.0)
            r?.rasterSaturation = NSExpression(forConstantValue: dim.1)
        }
        (style.layer(withIdentifier: "track-line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: p.prediction)
        (style.layer(withIdentifier: "track-dot") as? MLNCircleStyleLayer)?.circleColor = NSExpression(forConstantValue: p.prediction)
    }

    private func tick() {
        guard styleReady, let model, let map = mapView else { return }
        tickCount += 1
        let berth = model.berthMode
        let ownEvery = isThermalThrottled ? (berth ? 2 : 10) : (berth ? 1 : 5)
        let aisEvery = isThermalThrottled ? 10 : 5
        let doOwn = tickCount % ownEvery == 0
        let doAIS = tickCount % aisEvery == 0
        guard doOwn || doAIS else { return }
        let frame = model.mapFrame(includeTargets: doAIS)
        if doOwn, let r = ownLayer.write(frame, model: model, berthStore: berthStore, prefs: display?.core ?? OwnShipDisplayPrefs(), tickCount: tickCount, map: map) {
            follow(r.lat, r.lon, heading: r.heading, map: map)
        }
        if doAIS {
            aisLayer.write(frame, atonTargets: model.atonTargets, vectorMinutes: display?.vectorMinutes ?? 6, relativeVectors: display?.aisRelativeVectors ?? false)
            navLayer.writeBerthLines(berthStore, model: model)
            navLayer.writeRoute(routeStore, shipLengthMeters: model.ownDims?.length ?? 150)
            navLayer.writeTools(model: model)
            writeTrack()
        }
    }

    private func follow(_ lat: Double, _ lon: Double, heading: Double?, map: MLNMapView) {
        guard follow else { return }
        let c = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        if map.centerCoordinate.latitude != c.latitude || map.centerCoordinate.longitude != c.longitude { map.setCenter(c, animated: false) }
        // 艏向上模式下艏向缺失：保持当前朝向，不静默回北向上（ContentView 显示「艏向丢失」提示，审核 N-61）
        let dir: Double
        if orientation == .headUp { guard let h = heading else { return }; dir = h } else { dir = 0 }
        if abs(map.direction - dir) > 0.5 { map.setDirection(dir, animated: false) }
    }

    private func writeTrack() {
        let style = display?.trackStyle ?? .solidFade
        guard let t = trackLog, (t.revision != trackRev || style != lastTrackStyle) else { return }
        trackRev = t.revision
        lastTrackStyle = style
        var feats: [MLNShape & MLNFeature] = []
        switch style {
        case .solidFade:
            for chunk in t.recorder.fadedChunks() {
                var c = chunk.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                let pl = MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
                pl.attributes = ["kind": "seg", "alpha": chunk.alpha]
                feats.append(pl)
            }
        case .sixMinDots:
            for dot in t.recorder.sixMinuteDots() {
                let pt = MLNPointFeature()
                pt.coordinate = CLLocationCoordinate2D(latitude: dot.point.lat, longitude: dot.point.lon)
                pt.attributes = ["kind": "dot", "alpha": 0.30 + 0.65 * dot.progress]
                feats.append(pt)
            }
        }
        trackSource?.shape = feats.isEmpty ? nil : MLNShapeCollectionFeature(shapes: feats)
    }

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
}
