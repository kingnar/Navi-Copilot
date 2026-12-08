import SwiftUI
import UserNotifications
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
    /// 靠泊告警监视（10 Hz，与视图生命周期无关；审核 N-53）。
    @ObservationIgnored private var monitor: BerthMonitor?

    func wireIfNeeded(systemDark: Bool) {
        guard !wired else { return }
        wired = true
        ThemeVeil.shared.apply(mode: settings.theme, level: settings.dimLevel)
        pushWeather()
        settings.systemDark = systemDark
        MLNOfflineStorage.shared.setMaximumAmbientCacheSize(UInt(max(0, settings.cacheMB)) * 1_048_576) { _ in }
        controller.model = model
        controller.display = display
        model.setCheckHorizon(display.checkHorizon)
        controller.onOwnInfo = { [weak self] in self?.ownInfo = $0 }
        controller.onPickS57 = { [weak self] in self?.pickedS57Features = $0 }
        controller.onCursorTap = { [weak self] c in self?.cursorCoord = (c.latitude, c.longitude) }
        monitor = BerthMonitor(model: model, store: berths, alarm: alarm, display: display)
        monitor?.start()
        model.berthLines = { [weak self] in self?.berths.lines ?? [] }
        controller.berthStore = berths
        controller.routeStore = routes
        controller.chartHint = { [weak self] in self?.chartHint = $0 }
        controller.chartStore = charts
        #if DEBUG
        // 模拟器验收：simctl 点不了文件选择器，用启动参数 `-debugImportCharts "/path/a.zip;/path/b.001"` 依次导入。
        if let paths = UserDefaults.standard.string(forKey: "debugImportCharts") {
            let store = charts
            Task { @MainActor in for p in paths.split(separator: ";") { await store.importFile(URL(fileURLWithPath: String(p))) } }
        }
        #endif
        model.onTick = { [weak self] snap in
            guard let self else { return }
            // 仅实船模式推进航线 / 走锚 / ROT / 轨迹；演示与回放一律不碰实船状态（审核 C-01）
            if self.model.allowsLiveSideEffects {
                if self.routes.tick(snap, at: self.model.now, shipLengthMeters: self.model.ownDims?.length ?? 150) {
                    self.alarm.beepOnce()
                }
                self.alarm.anchorUpdate(
                    dragging: self.model.anchorStatus?.dragging == true,
                    active: self.model.anchorWatch.active,
                    positionValid: snap.position?.fresh == true
                )
                self.alarm.rotUpdate(snap)
                self.track.tick(snap, mmsi: self.model.currentOwnMMSI)
            } else {
                self.alarm.resetAnchor()   // 切入演示 / 回放时停掉已在响的走锚 / 数据丢失提示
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
        controller.onFollowDisabled = { [weak self] in self?.settings.follow = false }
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
            if model.isLive || model.anchorWatch.active || model.berthMode { postBackgroundNotice() }
            guard model.isLive, bgTask == .invalid else { return }
            bgTask = UIApplication.shared.beginBackgroundTask(withName: "navi-link") { [weak self] in
                // 过期回调在主线程同步执行：异步 Task 可能晚于回调返回，系统会因超时终止 App（审核 N-15）
                MainActor.assumeIsolated {
                    self?.model.suspendForBackground()
                    self?.endBG()
                }
            }
        case .active:
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.bgNoticeID])
            endBG()
            model.resumeFromBackground()
        default:
            break
        }
    }

    static let bgNoticeID = "navi.background-notice"

    /// 开启锚更 / 靠泊模式时调用：首次会弹出通知权限请求（只用于「后台不监视」提醒）。
    func requestNotificationAuthIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// 进后台即提醒：App 在后台不监视，约 30 s 后断线，靠泊 / 走锚 / ROT 告警全部停止（审核 N-57）。
    private func postBackgroundNotice() {
        let c = UNMutableNotificationContent()
        c.title = "领航助手已转入后台"
        c.body = "后台不监视：靠泊、走锚、ROT 告警已暂停，约 30 秒后数据源断开。请回到前台。"
        c.sound = .default
        c.interruptionLevel = .timeSensitive
        let req = UNNotificationRequest(identifier: Self.bgNoticeID, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        UNUserNotificationCenter.current().add(req)
    }

    private func endBG() {
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }
}
