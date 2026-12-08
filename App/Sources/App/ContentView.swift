import SwiftUI
@preconcurrency import MapLibre
import NaviCore
import S57Kit

struct ContentView: View {
    @State private var model = ConnectionModel()
    @State private var settings = AppSettings()
    @State private var tiles = TileLayerStore()
    @State private var showLayers = false
    @State private var controller = MapController()
    @State private var fps = 0.0
    @State private var showDisclaimer = true
    /// 署名条：启动时显示几秒后自动收起；署名内容变化（开关天气 / 换底图）时再显示几秒。完整署名随时可在「关于」页与地图左下角 ⓘ 查看。
    @State private var showAttribution = true
    private let autoHideSeconds: UInt64 = 3
    @State private var showSettings = false
    @State private var berths = BerthStore()
    @State private var showBerths = false
    @State private var alarm = BerthAlarm()
    @State private var routes = RouteStore()
    @State private var weather = WeatherModel()
    @State private var track = TrackLog()
    @State private var showWeather = false
    @State private var charts = ChartStore()
    @State private var showCharts = false
    @State private var showAbout = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemScheme
    @State private var bgTask = UIBackgroundTaskIdentifier.invalid
    @State private var chartHint: String?
    @State private var display = DisplayPrefs()
    @State private var ownInfo: OwnShipDisplayInfo?
    @State private var showQuickOwn = false

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "v\(v) (\(b))"
    }

    var body: some View {
        let pal = Palette.of(settings.theme)
        TabView {
            mapTab.tabItem { Label("海图", systemImage: "map") }
            TargetListView(model: model, settings: settings).tabItem { Label("目标", systemImage: "triangle") }
            RoutesTabView(routes: routes, model: model, settings: settings, track: track).tabItem { Label("航线", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
            SourcesView(model: model).tabItem { Label("数据源", systemImage: "antenna.radiowaves.left.and.right") }
        }
        .tint(pal.accent(settings.theme))
        .preferredColorScheme(settings.themeChoice == .auto ? nil : (settings.theme == .day ? .light : .dark))
        .onChange(of: systemScheme) { settings.systemDark = systemScheme == .dark }
        .onAppear { ThemeVeil.shared.apply(mode: settings.theme, level: settings.dimLevel); pushWeather(); settings.systemDark = systemScheme == .dark; MLNOfflineStorage.shared.setMaximumAmbientCacheSize(UInt(settings.cacheMB) * 1_048_576) { _ in }; controller.model = model; controller.display = display; model.setCheckHorizon(display.checkHorizon); controller.onOwnInfo = { ownInfo = $0 }; model.berthLines = { [berths] in berths.lines }; controller.berthStore = berths; controller.routeStore = routes; controller.chartHint = { chartHint = $0 }; controller.chartStore = charts; model.onTick = { [routes, alarm, track, model] snap in if routes.tick(snap, at: ProcessInfo.processInfo.systemUptime) { alarm.beepOnce() }; track.tick(snap, mmsi: model.currentOwnMMSI); alarm.rotUpdate(snap) }; controller.trackLog = track; controller.onRegionChange = { [weather] b in weather.viewChanged(south: b.sw.latitude, west: b.sw.longitude, north: b.ne.latitude, east: b.ne.longitude) }; controller.onMapTap = { c in berths.draft.append(GeoPoint(lat: c.latitude, lon: c.longitude)) }; sync(); controller.setTileLayers(tiles.resolved()); model.autoConnectRememberedIfIdle() }
        .onChange(of: scenePhase) { handlePhase(scenePhase) }
        .onChange(of: model.link) { UIApplication.shared.isIdleTimerDisabled = model.isLive }
        .onChange(of: charts.revision) { controller.applyCharts() }
        .onChange(of: display.checkHorizon) { model.setCheckHorizon(display.checkHorizon) }
        .onChange(of: weather.revision) { pushWeather() }
        .onChange(of: tiles.layers) { controller.setTileLayers(tiles.resolved()); sync() }
        .onChange(of: settings.theme) { sync(); ThemeVeil.shared.apply(mode: settings.theme, level: settings.dimLevel) }
        .onChange(of: settings.dimLevel) { ThemeVeil.shared.apply(mode: settings.theme, level: settings.dimLevel) }
        .onChange(of: settings.orientation) { sync() }
        .onChange(of: settings.follow) { sync() }
        .onChange(of: settings.baseStyle) { sync() }
        .onChange(of: settings.owSeamap) { sync() }
        .onChange(of: settings.owSeascape) { sync() }
        .onChange(of: settings.mtRevision) { sync() }
        .sheet(isPresented: $showLayers) { LayersView(store: tiles, controller: controller, userAgent: NaviUserAgent.value, settings: settings) }
        .sheet(isPresented: $showWeather) { WeatherView(weather: weather, routes: routes, model: model) }
        .sheet(isPresented: $showAbout) { AboutView(version: version) }
        .sheet(isPresented: $showCharts) { ChartsView(store: charts, controller: controller) }
        .sheet(isPresented: $showBerths) { BerthView(store: berths, controller: controller, startDraw: { berths.startDrawing() }) }
        .sheet(isPresented: $showSettings) { SettingsView(settings: settings, alarm: alarm, display: display, model: model).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showQuickOwn) { OwnShipQuickSheet(model: model) }
    }

    /// 前后台（FMEA #7）：进入后台先用 beginBackgroundTask 保持连接一段宽限期；宽限到期才断线，回前台重连。.inactive 不处理。
    private func handlePhase(_ p: ScenePhase) {
        switch p {
        case .background:
            guard model.isLive, bgTask == .invalid else { return }
            bgTask = UIApplication.shared.beginBackgroundTask(withName: "navi-link") { [model] in
                Task { @MainActor in model.suspendForBackground(); endBG() }   // 回调不保证在主线程（审 P08）
            }
        case .active:
            endBG()
            model.resumeFromBackground()
        default: break
        }
    }

    private func endBG() {
        if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask); bgTask = .invalid }
    }

    private func pushWeather() {
        controller.setWeather(points: weather.points, kinds: (weather.wind, weather.pressure, weather.waves, weather.currents), show: weather.show)
    }

    private func sync() {
        controller.theme = settings.theme
        controller.orientation = settings.orientation
        controller.follow = settings.follow
        controller.styleFailed = { [settings] msg in
            // 错误信息里可能带请求地址（含密钥），一律抹掉
            var m = msg
            if let k = MapTilerKey.saved { m = m.replacingOccurrences(of: k, with: "***") }
            settings.styleNote = m; settings.baseStyle = .offline
        }
        controller.selection = settings.styleSelection(rasterBase: tiles.baseLayer != nil)
        controller.frameLog = { fps = $0 }
    }

    private var mapTab: some View {
        ZStack {
            NaviMapView(controller: controller).ignoresSafeArea()
            VStack {
                HStack(alignment: .top) {
                    readout
                    Spacer()
                    controls
                }
                if let banner = model.boardingBanner {
                    HStack {
                        Image(systemName: "ferry.fill").foregroundStyle(.blue)
                        Text(banner).font(.caption.weight(.semibold))
                        Spacer()
                        Button("核对") { showQuickOwn = true }.buttonStyle(.bordered).controlSize(.mini)
                        Button { model.dismissBoardingBanner() } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                if let c = model.ownCandidate {
                    HStack {
                        Text("疑似本船：\(c.name ?? "MMSI \(c.mmsi)")" + (c.dims.map { String(format: " (%.0f×%.0f m)", $0.length, $0.beam) } ?? ""))
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Button("确认本船") { model.adoptOwnCandidate() }.buttonStyle(.borderedProminent).controlSize(.mini)
                        Button("忽略") { model.dismissOwnCandidate() }.buttonStyle(.bordered).controlSize(.mini)
                    }
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                Spacer()
                if berths.drawing { drawBar }
                if let g = model.backgroundGap {
                    Label(g == .reconnecting ? "后台期间已断线，正在重连——读数为空或过期，勿使用" : "已重连：刚才有一段数据空档，读数已恢复",
                          systemImage: g == .reconnecting ? "wifi.exclamationmark" : "checkmark.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(settings.theme == .day ? Color.white : Color.black)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(g == .reconnecting ? Color.red : Color.green.opacity(0.8), in: RoundedRectangle(cornerRadius: 8))
                }
                RoutePanelView(store: routes, settings: settings).frame(maxWidth: .infinity, alignment: .leading)
                if model.berthMode && alarm.enabled && alarm.lowVolume {
                    Label("系统音量过低，告警声音可能听不到——以画面告警为准", systemImage: "speaker.slash.fill").font(.caption.weight(.semibold)).foregroundStyle(settings.theme == .day ? Color.white : Color.black)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color.orange, in: RoundedRectangle(cornerRadius: 8))
                }
                vectorBar
                if model.berthMode { BerthGaugeView(model: model, store: berths, settings: settings, alarm: alarm, onOpenOwnShip: { showQuickOwn = true }).frame(maxWidth: .infinity, alignment: .leading) }
                if let h = chartHint { Text(h).font(.caption).foregroundStyle(.orange).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).frame(maxWidth: .infinity, alignment: .leading) }
                if showAttribution, let a = attribution { HStack { Spacer(); Text(a).font(.caption2).padding(4).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6)) }.padding(.bottom, 2) }
                if showDisclaimer && !model.berthMode { disclaimer }   // 靠泊页面板很高，免责声明暂收起（「关于」页仍可查看），避免顶出屏幕
            }
            .padding(10)
            .animation(.easeInOut(duration: 0.3), value: showAttribution)
            .animation(.easeInOut(duration: 0.3), value: showDisclaimer)
            // 免责声明：打开软件时固定显示几秒后自动收起（也可点 ✕ 提前关）
            .task {
                try? await Task.sleep(nanoseconds: autoHideSeconds * 1_000_000_000)
                showDisclaimer = false
            }
            // 署名条：启动时及署名内容变化时显示几秒后自动收起；完整署名在「关于」页与地图左下角 ⓘ
            .task(id: attribution) {
                showAttribution = true
                try? await Task.sleep(nanoseconds: autoHideSeconds * 1_000_000_000)
                if !Task.isCancelled { showAttribution = false }
            }
        }
    }

    /// 许可要求的署名：启动与变化时显示数秒（见上），之后收起。
    private var attribution: String? {
        // 天气图层开启时常显数据署名（Open-Meteo CC BY 4.0；Copernicus Marine 浪 / 海流）（审 P16）
        var wx: [String] = []
        if weather.show {
            if weather.needsForecast { wx.append("Weather data by Open-Meteo.com (CC BY 4.0)") }
            if weather.needsMarine { wx.append(weather.marineSource.contains("Copernicus") ? "Waves/currents: E.U. Copernicus Marine Service" : "Marine data by Open-Meteo.com (CC BY 4.0)") }
        }
        let a = Array(Set(tiles.activeLayers.map(\.spec.attribution).filter { !$0.isEmpty } + [settings.styleSelection(rasterBase: tiles.baseLayer != nil).attribution].compactMap { $0 } + wx)).sorted()
        return a.isEmpty ? nil : a.joined(separator: "｜")
    }

    /// 矢量时间快调条 + 图例：线长 = 所选分钟数的航程；刻度、左右色与线型、ROT 过旧提示。
    private var vectorBar: some View {
        let berth = model.berthMode
        let mins = Int(display.vectorMinutes)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Button { display.stepMinutes(-1) } label: { Image(systemName: "minus").frame(width: 44, height: 36) }
                    .disabled(display.vectorMinutes <= (OwnShipDisplayPrefs.minuteChoices.first ?? 1))
                Text("矢量 \(mins) 分钟").font(.callout.weight(.semibold).monospacedDigit()).frame(minWidth: 96)
                Button { display.stepMinutes(1) } label: { Image(systemName: "plus").frame(width: 44, height: 36) }
                    .disabled(display.vectorMinutes >= (OwnShipDisplayPrefs.minuteChoices.last ?? 30))
                Button { display.straightVector.toggle() } label: {
                    Text(display.straightVector ? "直线 ✓" : "直线").font(.caption.weight(.semibold)).frame(minWidth: 44, minHeight: 36)
                }
                Spacer(minLength: 0)
            }
            .buttonStyle(.bordered).controlSize(.small)
            Text(berth
                 ? "线长 = \(mins) 分钟航程｜刻度每 30 秒｜红 = 向左舷（短划线），绿 = 向右舷（点线）｜圆点 首大 中 尾小｜橙色十字 = 支点"
                 : "线长 = \(mins) 分钟航程｜刻度每 1 分钟（粗 = 6 分钟）｜红 = 向左（短划线），绿 = 向右（点线）")
                .font(.caption2).foregroundStyle(.secondary)
            if let n = vectorNotice { Text(n).font(.caption2.weight(.semibold)).foregroundStyle(.orange) }
        }
        .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 矢量降级提示：ROT 过旧 / 快速转向时改直线，助泊无旋转数据时不画首中尾弧线。
    private var vectorNotice: String? {
        guard let i = ownInfo else { return nil }
        switch i.straightReason {
        case .rotStale?: return "ROT 过旧（超过 15 秒）：矢量改直线"
        case .fastTurn?: return "快速转向（ROT ±127）：无定量，矢量改直线"
        default: break
        }
        if i.berth && !i.hasBodyVectors { return "无旋转趋势或 ROT 不可用：不画首 / 中 / 尾预测弧线" }
        return nil
    }

    private var readout: some View {
        let s = model.snapshot
        return VStack(alignment: .leading, spacing: 3) {
            Button { showQuickOwn = true } label: {
                ownCapsule
            }.buttonStyle(.plain)
            // 过期读数不显示数值（FMEA #1：不得用旧值冒充当前）
            line("HDG", s.heading.flatMap { $0.fresh ? String(format: "%.0f°", $0.value) : nil }, stale: s.heading.map { !$0.fresh } ?? false)
            line("COG", s.velocity.flatMap { $0.fresh ? $0.value.cogTrue.map { String(format: "%.0f°", $0) } : nil }, stale: s.velocity.map { !$0.fresh } ?? false)
            line("SOG", s.velocity.flatMap { $0.fresh ? $0.value.sogKnots.map { Fmt.speed($0, settings.speed) } : nil }, stale: s.velocity.map { !$0.fresh } ?? false)
            if let w = model.stwKnots { line("STW", Fmt.speed(w, settings.speed)) }
            if let dep = model.bridgeDepthMeters { line("DEP", String(format: "%.1f m", dep)) }
            if let wnd = model.bridgeWind { line("WND", String(format: "%.0f° %.1f kn", wnd.angleDeg, wnd.speedKnots)) }
            #if DEBUG
            Text(String(format: "%.0f fps", fps)).font(.caption2).foregroundStyle(.secondary)
            #endif
        }
        .font(.callout.monospacedDigit())
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var ownCapsule: some View {
        let p = model.profile
        let name = model.ownStaticInfo?.name
        let sizeText = p.effectiveDims.map { String(format: "%.0f×%.0fm", $0.length, $0.beam) } ?? (model.isLive ? "等AIS尺寸" : "点填本船")
        let draftText = p.draught.map { String(format: "%.1fm", $0) }
        HStack(spacing: 4) {
            Circle()
                .fill(p.effectiveDims != nil ? (p.dimsSource == .ais ? Color.green : Color.orange) : Color.secondary)
                .frame(width: 6, height: 6)
            Text([name, sizeText, draftText].compactMap { $0 }.joined(separator: " · "))
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
            if let q = model.snapshot.gnssQuality {
                Text(q).font(.caption2).padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Color.green.opacity(0.18), in: Capsule())
            }
        }
        .padding(.bottom, 2)
    }

    private func line(_ k: String, _ v: String?, stale: Bool = false) -> some View {
        HStack { Text(k).foregroundStyle(.secondary).frame(width: 36, alignment: .leading); Text(v ?? (stale ? "过期" : "—")).foregroundStyle(stale ? Color.orange : Color.primary) }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            ctl(settings.orientation == .north ? "safari" : "location.north.line") {
                settings.orientation = settings.orientation == .north ? .headUp : .north
            }
            ctl(settings.follow ? "scope" : "location.slash") { settings.follow.toggle() }
            modeButton
            ctl(weather.show ? "cloud.sun.fill" : "cloud.sun") { showWeather = true }
            ctl("ruler") { showBerths = true }
            ctl("map.fill") { showCharts = true }
            ctl("square.3.layers.3d") { showLayers = true }
            ctl("gearshape") { showSettings = true }
            ctl("info.circle") { showAbout = true }
        }
    }

    /// 航行 / 靠泊模式：图标 + 文字，靠泊时整块橙底，一眼区分。
    private var modeButton: some View {
        let berth = model.berthMode
        return Button { model.berthMode.toggle() } label: {
            VStack(spacing: 1) {
                Image(systemName: berth ? "ferry.fill" : "steeringwheel").font(.system(size: 20))
                Text(berth ? "靠泊" : "航行").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(berth ? (settings.theme == .day ? Color.white : Color.black) : Color.primary)
            .frame(width: 44, height: 44)
            .background(berth ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.regularMaterial), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityLabel(berth ? "当前靠泊模式，点按切到航行模式" : "当前航行模式，点按切到靠泊模式")
    }

    private var drawBar: some View {
        HStack {
            Text("点选泊位线端点：已选 \(berths.draft.count) 点").font(.callout)
            Spacer()
            Button("撤销") { _ = berths.draft.popLast() }.disabled(berths.draft.isEmpty)
            Button("完成") {
                let c = controller.centerAndZoom
                let water = controller.ownPosition ?? c.map { GeoPoint(lat: $0.lat, lon: $0.lon) } ?? berths.draft.first ?? GeoPoint(lat: 0, lon: 0)
                berths.finishDrawing(kind: berths.drawKind, waterPoint: water)
            }.disabled(berths.draft.count < 2)
            Button("取消", role: .destructive) { berths.cancelDrawing() }
        }
        .padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private func ctl(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 44, height: 44) }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var disclaimer: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("领航助手 \(version)｜\(S57KitInfo.supportedEdition)").font(.caption.weight(.semibold))
                Text(NaviCoreInfo.disclaimer).font(.caption2)
            }
            Spacer()
            Button { showDisclaimer = false } label: { Image(systemName: "xmark.circle.fill") }.foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .padding(.bottom, 44) // 避开 MapLibre 的 logo 与归属按钮（许可要求保持可见）
    }
}
