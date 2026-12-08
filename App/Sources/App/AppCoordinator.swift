import SwiftUI
import Observation
@preconcurrency import MapLibre
import NaviCore

/// 全局应用协调器：收拢原 `ContentView.onAppear` 中 18 个跨模块接线、前后台宽限与热状态监控。
@MainActor
@Observable
final class AppCoordinator {
    let model = ConnectionModel()
    let settings = AppSettings()
    let tiles = TileLayerStore()
    let controller = MapController()
    let berths = BerthStore()
    let alarm = BerthAlarm()
    let routes = RouteStore()
    let weather = WeatherModel()
    let track = TrackLog()
    let charts = ChartStore()
    let display = DisplayPrefs()

    var fps = 0.0
    var chartHint: String?
    var ownInfo: OwnShipDisplayInfo?
    var pickedS57Features: [PickedS57Feature] = []
    var cursorCoord: (lat: Double, lon: Double)?
    private var wired = false
    private var bgTask = UIBackgroundTaskIdentifier.invalid

    func wireIfNeeded(systemDark: Bool) {
        guard !wired else { return }
        wired = true
        ThemeVeil.shared.apply(mode: settings.theme, level: settings.dimLevel)
        pushWeather()
        settings.systemDark = systemDark
        MLNOfflineStorage.shared.setMaximumAmbientCacheSize(UInt(settings.cacheMB) * 1_048_576) { _ in }
        controller.model = model
        controller.display = display
        model.setCheckHorizon(display.checkHorizon)
        controller.onOwnInfo = { [weak self] in self?.ownInfo = $0 }
        controller.onPickS57 = { [weak self] in self?.pickedS57Features = $0 }
        controller.onCursorTap = { [weak self] c in self?.cursorCoord = (c.latitude, c.longitude) }
        model.berthLines = { [weak self] in self?.berths.lines ?? [] }
        controller.berthStore = berths
        controller.routeStore = routes
        controller.chartHint = { [weak self] in self?.chartHint = $0 }
        controller.chartStore = charts
        model.onTick = { [weak self] snap in
            guard let self else { return }
            if self.routes.tick(snap, at: self.model.now, shipLengthMeters: self.model.ownDims?.length ?? 150) {
                self.alarm.beepOnce()
            }
            self.track.tick(snap, mmsi: self.model.currentOwnMMSI)
            if !self.model.isNonRealTimeReplay {
                self.alarm.rotUpdate(snap)
            }
        }
        controller.trackLog = track
        controller.onRegionChange = { [weak self] b in
            self?.weather.viewChanged(south: b.sw.latitude, west: b.sw.longitude, north: b.ne.latitude, east: b.ne.longitude)
        }
        controller.onMapTap = { [weak self] c in
            self?.berths.draft.append(GeoPoint(lat: c.latitude, lon: c.longitude))
        }
        syncMapSettings()
        controller.setTileLayers(tiles.resolved())
        model.autoConnectRememberedIfIdle()
    }

    func pushWeather() {
        controller.setWeather(points: weather.points, kinds: (weather.wind, weather.pressure, weather.waves, weather.currents), show: weather.show)
    }

    func syncMapSettings() {
        controller.theme = settings.theme
        controller.orientation = settings.orientation
        controller.follow = settings.follow
        controller.styleFailed = { [weak self] msg in
            guard let self else { return }
            var m = msg
            if let k = MapTilerKey.saved { m = m.replacingOccurrences(of: k, with: "***") }
            self.settings.styleNote = m
            self.settings.baseStyle = .offline
        }
        controller.selection = settings.styleSelection(rasterBase: tiles.baseLayer != nil)
        controller.frameLog = { [weak self] in self?.fps = $0 }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            model.recorder.sync()      // 进后台先把缓冲落盘（即便后台宽限随后断线也不丢已收数据）
            guard model.isLive, bgTask == .invalid else { return }
            bgTask = UIApplication.shared.beginBackgroundTask(withName: "navi-link") { [weak self] in
                Task { @MainActor in
                    self?.model.suspendForBackground()
                    self?.endBG()
                }
            }
        case .active:
            endBG()
            model.resumeFromBackground()
        default:
            break
        }
    }

    private func endBG() {
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }
}
