import SwiftUI
@preconcurrency import MapLibre
import NaviCore
import S57Kit

struct ContentView: View {
    @State private var coordinator = AppCoordinator()
    @State private var showLayers = false
    @State private var showDisclaimer = true
    @State private var showAttribution = true
    private let autoHideSeconds: UInt64 = 3
    @State private var showSettings = false
    @State private var showBerths = false
    @State private var showWeather = false
    @State private var showCharts = false
    @State private var showAbout = false
    @State private var showQuickOwn = false
    @State private var showLogs = false
    @State private var showTrialROT = false
    @State private var eblPicking = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.horizontalSizeClass) private var hSizeClass

    private var model: ConnectionModel { coordinator.model }
    private var settings: AppSettings { coordinator.settings }
    private var tiles: TileLayerStore { coordinator.tiles }
    private var controller: MapController { coordinator.controller }
    private var berths: BerthStore { coordinator.berths }
    private var alarm: BerthAlarm { coordinator.alarm }
    private var routes: RouteStore { coordinator.routes }
    private var weather: WeatherModel { coordinator.weather }
    private var track: TrackLog { coordinator.track }
    private var charts: ChartStore { coordinator.charts }
    private var display: DisplayPrefs { coordinator.display }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "v\(v) (\(b))"
    }

    var body: some View {
        let pal = Palette.of(settings.theme)
        TabView {
            mapTab.tabItem { Label("海图", systemImage: "map") }
            TargetListView(model: model, settings: settings, berthStore: berths) { lat, lon in
                controller.focus(lat: lat, lon: lon, zoom: 15)
            }.tabItem { Label("目标", systemImage: "triangle") }
            RoutesTabView(routes: routes, model: model, settings: settings, track: track, activeChartDatumNote: controller.activeChartDatumNote)
                .tabItem { Label("航线", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
            SourcesView(model: model).tabItem { Label("数据源", systemImage: "antenna.radiowaves.left.and.right") }
        }
        .tint(pal.accent(settings.theme))
        .preferredColorScheme(settings.themeChoice == .auto ? nil : (settings.theme == .day ? .light : .dark))
        .onChange(of: systemScheme) { settings.systemDark = systemScheme == .dark }
        .onAppear { coordinator.wireIfNeeded(systemDark: systemScheme == .dark) }
        .onChange(of: scenePhase) { coordinator.handleScenePhase(scenePhase) }
        .onChange(of: model.link) { UIApplication.shared.isIdleTimerDisabled = model.isLive }
        .onChange(of: charts.revision) { controller.applyCharts() }
        .onChange(of: display.checkHorizon) { model.setCheckHorizon(display.checkHorizon) }
        .onChange(of: weather.revision) { coordinator.pushWeather() }
        .onChange(of: tiles.layers) { controller.setTileLayers(tiles.resolved()); coordinator.syncMapSettings() }
        .onChange(of: settings.theme) { coordinator.syncMapSettings(); ThemeVeil.shared.apply(mode: settings.theme, level: settings.dimLevel) }
        .onChange(of: settings.dimLevel) { ThemeVeil.shared.apply(mode: settings.theme, level: settings.dimLevel) }
        .onChange(of: settings.orientation) { coordinator.syncMapSettings() }
        .onChange(of: settings.follow) { coordinator.syncMapSettings() }
        .alert("向引航插头发送 AIS 静态查询？", isPresented: Binding(get: { model.queryConsentNeeded }, set: { if !$0 { model.queryConsentNeeded = false } })) {
            Button("允许") { model.resolveQueryConsent(allow: true) }
            Button("不允许", role: .cancel) { model.resolveQueryConsent(allow: false) }
        } message: {
            Text("App 会写入 $ECAIQ,SSD / VSD 以取回本船尺寸与吃水。部分插头会把该语句转发到船载 AIS 总线，仅当你确认插头只读设备或允许时再选「允许」。可随时在数据源页更改；不允许时仍可手填或手动查询。")
        }
        .onChange(of: settings.baseStyle) { coordinator.syncMapSettings() }
        .onChange(of: settings.owSeamap) { coordinator.syncMapSettings() }
        .onChange(of: settings.owSeascape) { coordinator.syncMapSettings() }
        .onChange(of: settings.mtRevision) { coordinator.syncMapSettings() }
        .sheet(isPresented: $showLayers) { LayersView(store: tiles, controller: controller, userAgent: NaviUserAgent.value, settings: settings) }
        .sheet(isPresented: $showWeather) { WeatherView(weather: weather, routes: routes, model: model) }
        .sheet(isPresented: $showAbout) { AboutView(version: version) }
        .sheet(isPresented: $showCharts) { ChartsView(store: charts, controller: controller) }
        .sheet(isPresented: $showBerths) { BerthView(store: berths, controller: controller, startDraw: { berths.startDrawing() }) }
        .sheet(isPresented: $showSettings) { SettingsView(settings: settings, alarm: alarm, display: display, model: model).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showQuickOwn) { OwnShipQuickSheet(model: model) }
        .sheet(isPresented: $showLogs) { LogsReplayView(model: model) }
        .sheet(isPresented: Binding(get: { !coordinator.pickedS57Features.isEmpty }, set: { if !$0 { coordinator.pickedS57Features = [] } })) {
            S57PickSheet(features: coordinator.pickedS57Features, berthStore: berths, ownPosition: controller.ownPosition)
        }
    }

    private var mapTab: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let useSideSplit = (hSizeClass == .regular && isLandscape) || (isLandscape && geo.size.width >= 760)
            let isCompact = (hSizeClass == .compact)

            if useSideSplit {
                // iPad 横屏左右分屏：左侧海图 + 右侧独立靠泊/航线仪表栏
                HStack(spacing: 0) {
                    mapCanvas(isCompact: false, showEmbeddedBerth: false)
                    if model.berthMode || routes.active != nil {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                RoutePanelView(store: routes, settings: settings)
                                if model.berthMode {
                                    BerthGaugeView(model: model, store: berths, settings: settings, alarm: alarm, display: display, isCompactDevice: false, onOpenOwnShip: { showQuickOwn = true })
                                }
                                if showTrialROT { trialROTPanel }
                            }
                            .padding(10)
                        }
                        .frame(width: min(410, geo.size.width * 0.36))
                        .background(.ultraThinMaterial)
                    }
                }
            } else {
                // iPhone 竖屏 / iPad 竖屏：海图为主 + 底部紧凑抽屉
                mapCanvas(isCompact: isCompact, showEmbeddedBerth: true)
            }
        }
    }

    private func mapCanvas(isCompact: Bool, showEmbeddedBerth: Bool) -> some View {
        ZStack {
            NaviMapView(controller: controller).ignoresSafeArea()
            VStack(spacing: 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) { readout; recordingCapsule }
                    Spacer()
                    controls
                }
                replayBanner
                if let err = model.recorder.lastError {
                    HStack {
                        Label(err, systemImage: "exclamationmark.triangle.fill").font(.caption.weight(.semibold))
                        Spacer()
                        Button { model.recorder.lastError = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }
                    .foregroundStyle(.white).padding(8).background(Color.red, in: RoundedRectangle(cornerRadius: 8))
                }
                if let banner = model.boardingBanner {
                    HStack {
                        Image(systemName: "ferry.fill").foregroundStyle(.blue)
                        Text(banner).font(.caption.weight(.semibold))
                        Spacer()
                        Button("核对") { showQuickOwn = true }.buttonStyle(.bordered).controlSize(.mini)
                        Button { model.dismissBoardingBanner() } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }
                    .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                if let c = model.ownCandidate {
                    HStack {
                        Text("疑似本船：\(c.name ?? "MMSI \(c.mmsi)")" + (c.dims.map { String(format: " (%.0f×%.0f m)", $0.length, $0.beam) } ?? ""))
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Button("确认本船") { model.adoptOwnCandidate() }.buttonStyle(.borderedProminent).controlSize(.mini)
                        Button("忽略") { model.dismissOwnCandidate() }.buttonStyle(.bordered).controlSize(.mini)
                    }
                    .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                // 启用失败：一次性提示，可关闭（与「数据失效」分开，不会被后台循环清掉）
                if let n = model.anchorStartError {
                    HStack {
                        Label(n, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.bold())
                        Spacer()
                        Button { model.anchorStartError = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }
                    .foregroundStyle(.black).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color.yellow, in: RoundedRectangle(cornerRadius: 8))
                }
                // 数据失效：派生状态，位置恢复前常驻；持续 10 s 后转为可确认的声音告警
                if model.anchorDataLost {
                    Button { alarm.acknowledgeAnchorLoss() } label: {
                        Label("锚更失效：本船位置过期或缺失，走锚监视暂停" + (alarm.anchorDataLost ? (alarm.anchorLostAcknowledged ? " · 已确认静音" : " · 点此确认静音") : ""),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.bold()).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.black).padding(8).background(Color.yellow, in: RoundedRectangle(cornerRadius: 8))
                }
                if model.anchorWatch.active {
                    // 单行：出链调整收进菜单，不再多占一行（底部栈已很满，多一行会把底部面板挤到 Tab 栏下面）
                    HStack(spacing: 8) {
                        // 「锁屏 / 后台不监视」是安全提示，不得被截断：文案收紧并允许缩放到 75%
                        Label(String(format: "锚更：半径 %.0f m · 锁屏/后台不监视", model.anchorWatch.alarmRadiusMeters), systemImage: "pin.circle.fill")
                            .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
                        Spacer(minLength: 4)
                        Menu {
                            Section(String(format: "出链 %.0f m（≈ %.1f 节）· 半径同步联动", model.anchorWatch.scopeMeters, model.anchorWatch.scopeMeters / 27.5)) {
                                Button("出链 +10 m") { model.adjustAnchorScope(by: 10) }
                                Button("出链 −10 m") { model.adjustAnchorScope(by: -10) }
                            }
                        } label: { Image(systemName: "link") }
                        Button { model.anchorWatch.alarmRadiusMeters = max(20, model.anchorWatch.alarmRadiusMeters - 10) } label: { Image(systemName: "minus") }
                        Button { model.anchorWatch.alarmRadiusMeters = min(2000, model.anchorWatch.alarmRadiusMeters + 10) } label: { Image(systemName: "plus") }
                    }
                    .buttonStyle(.bordered).controlSize(.mini)
                    .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                if !model.replaying, let aw = model.anchorStatus, aw.dragging {
                    Button { alarm.acknowledgeAnchor() } label: {
                        Label(String(format: "走锚警告！距锚位 %.0f m（BRG %.0f°）%@", aw.distanceMeters, aw.bearingToAnchorDeg, alarm.anchorAcknowledged ? " · 已确认静音" : " · 点此确认静音"), systemImage: "exclamationmark.octagon.fill")
                            .font(.caption.bold()).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(settings.theme == .day ? Color.white : Color.black)
                    .padding(8).background(Color.red, in: RoundedRectangle(cornerRadius: 8))
                }
                if settings.orientation == .headUp, model.snapshot.heading?.fresh != true {
                    Label("艏向丢失：海图保持当前朝向，勿按艏向上读图", systemImage: "location.north.line.fill")
                        .font(.caption.bold()).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.85), in: RoundedRectangle(cornerRadius: 8)).foregroundStyle(.black)
                }
                if alarm.dataLost {
                    Button { alarm.acknowledge() } label: {
                        Label(alarm.dataLostAcknowledged ? "靠泊数据丢失（已确认）：读数不可用" : "靠泊数据丢失！位置 / 航速 / 艏向已过期，勿依赖读数（点此确认静音）", systemImage: "wifi.exclamationmark")
                            .font(.caption.bold()).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(settings.theme == .day ? Color.white : Color.black)
                    .padding(8).background(Color.red, in: RoundedRectangle(cornerRadius: 8))
                }
                if display.aisRelativeVectors {
                    Text("⚠︎ 相对本船运动矢量（Relative Courses）").font(.caption2.bold())
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Color.orange.opacity(0.85), in: Capsule())
                        .foregroundStyle(settings.theme == .day ? Color.white : Color.black)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer()
                if berths.drawing { drawBar }
                if eblPicking {
                    HStack {
                        Text("请在海图上点击 EBL/VRM 目标位置").font(.caption.bold())
                        Spacer()
                        Button("取消") { eblPicking = false; controller.eblPickMode = false }.buttonStyle(.bordered).controlSize(.mini)
                    }.padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                if let g = model.backgroundGap {
                    Label(g == .reconnecting ? "后台期间已断线，正在重连——读数为空或过期，勿使用" : "已重连：刚才有一段数据空档，读数已恢复",
                          systemImage: g == .reconnecting ? "wifi.exclamationmark" : "checkmark.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(settings.theme == .day ? Color.white : Color.black)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(g == .reconnecting ? Color.red : Color.green.opacity(0.8), in: RoundedRectangle(cornerRadius: 8))
                }
                if showEmbeddedBerth {
                    RoutePanelView(store: routes, settings: settings).frame(maxWidth: .infinity, alignment: .leading)
                    if showTrialROT { trialROTPanel }
                }
                if model.berthMode && alarm.enabled && alarm.lowVolume {
                    Label("系统音量过低，告警声音可能听不到——以画面告警为准", systemImage: "speaker.slash.fill").font(.caption.weight(.semibold)).foregroundStyle(settings.theme == .day ? Color.white : Color.black)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color.orange, in: RoundedRectangle(cornerRadius: 8))
                }
                vectorBar
                if showEmbeddedBerth && model.berthMode {
                    BerthGaugeView(model: model, store: berths, settings: settings, alarm: alarm, display: display, isCompactDevice: isCompact, onOpenOwnShip: { showQuickOwn = true })
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let h = coordinator.chartHint { Text(h).font(.caption).foregroundStyle(.orange).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).frame(maxWidth: .infinity, alignment: .leading) }
                if showAttribution, let a = attribution { HStack { Spacer(); Text(a).font(.caption2).padding(4).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6)) }.padding(.bottom, 2) }
                if showDisclaimer && !model.berthMode { disclaimer }
            }
            .padding(10)
            .animation(.easeInOut(duration: 0.3), value: showAttribution)
            .animation(.easeInOut(duration: 0.3), value: showDisclaimer)
            .task {
                try? await Task.sleep(nanoseconds: autoHideSeconds * 1_000_000_000)
                showDisclaimer = false
            }
            .task(id: attribution) {
                showAttribution = true
                try? await Task.sleep(nanoseconds: autoHideSeconds * 1_000_000_000)
                if !Task.isCancelled { showAttribution = false }
            }
        }
    }

    private var trialROTPanel: some View {
        let val = display.trialRotDegPerMin ?? 0
        let sog = model.snapshot.velocity?.fresh == true ? (model.snapshot.velocity?.value.sogKnots ?? 0) : 0
        let radiusStr: String = {
            guard sog >= 1.0, abs(val) >= 0.5 else { return "需 SOG ≥ 1 kn" }
            let rMeters = (sog * Units.mpsPerKnot) / (abs(val) * .pi / 10800)
            return String(format: "R ≈ %.0f m (%.2f nm)", rMeters, rMeters / Units.metresPerNauticalMile)
        }()
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(String(format: "试验 ROT：%+.0f °/min", val)).font(.caption.bold().monospacedDigit())
                Spacer()
                Text(radiusStr).font(.caption2.monospacedDigit()).foregroundStyle(.orange)
                Button("归零") { display.trialRotDegPerMin = nil; showTrialROT = false }.buttonStyle(.bordered).controlSize(.mini)
            }
            Slider(value: Binding(get: { display.trialRotDegPerMin ?? 0 }, set: { display.trialRotDegPerMin = abs($0) < 0.5 ? 0 : $0 }), in: -30...30, step: 1)
        }
        .padding(8).frame(maxWidth: 430).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var attribution: String? {
        var wx: [String] = []
        if weather.show {
            if weather.needsForecast { wx.append("Weather data by Open-Meteo.com (CC BY 4.0)") }
            if weather.needsMarine { wx.append(weather.marineSource.contains("Copernicus") ? "Waves/currents: E.U. Copernicus Marine Service" : "Marine data by Open-Meteo.com (CC BY 4.0)") }
        }
        let a = Array(Set(tiles.activeLayers.map(\.spec.attribution).filter { !$0.isEmpty } + [settings.styleSelection(rasterBase: tiles.baseLayer != nil).attribution].compactMap { $0 } + wx)).sorted()
        return a.isEmpty ? nil : a.joined(separator: "｜")
    }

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
                Button { showTrialROT.toggle(); if !showTrialROT { display.trialRotDegPerMin = nil } } label: {
                    Text(showTrialROT ? "试转 ✓" : "试转").font(.caption.weight(.semibold)).frame(minWidth: 44, minHeight: 36)
                }
                Spacer(minLength: 0)
            }
            .buttonStyle(.bordered).controlSize(.small)
            Text(berth
                 ? "线长 = \(mins) 分钟航程｜刻度每 30 秒｜红 = 向左舷，绿 = 向右舷｜支点 = 橙色十字"
                 : "线长 = \(mins) 分钟航程｜刻度每 1 分钟（粗 = 6 分钟）｜红 = 向左，绿 = 向右")
                .font(.caption2).foregroundStyle(.secondary)
            if let n = vectorNotice { Text(n).font(.caption2.weight(.semibold)).foregroundStyle(.orange) }
        }
        .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var vectorNotice: String? {
        guard let i = coordinator.ownInfo else { return nil }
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
            Button { showQuickOwn = true } label: { ownCapsule }.buttonStyle(.plain)
            line("HDG", s.heading.flatMap { $0.fresh ? String(format: "%.0f°", $0.value) : nil }, stale: s.heading.map { !$0.fresh } ?? false)
            line("COG", s.velocity.flatMap { $0.fresh ? $0.value.cogTrue.map { String(format: "%.0f°", $0) } : nil }, stale: s.velocity.map { !$0.fresh } ?? false)
            line("SOG", s.velocity.flatMap { $0.fresh ? $0.value.sogKnots.map { Fmt.speed($0, settings.speed) } : nil }, stale: s.velocity.map { !$0.fresh } ?? false)
            if let w = model.stwKnots { line("STW", Fmt.speed(w, settings.speed)) }
            if let dep = model.bridgeDepthMeters { line("测深*", String(format: "%.1f m", dep)) }   // * 参考面取决于 DPT（含偏移）/ DBT（换能器下），见监视页
            if let sig = model.gnssSigmaMeters { line("σ", String(format: "%.1f m", sig)) }
            if let c = coordinator.cursorCoord, let pr = s.position, pr.fresh {
                let pos = pr.value
                let res = ManoeuvringAids.eblVrm(fromLat: pos.latitude, fromLon: pos.longitude, toLat: c.lat, toLon: c.lon)
                Text(String(format: "点 %03.0f° / %.2f nm", res.bearingDeg, res.distanceMeters / Units.metresPerNauticalMile))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            #if DEBUG
            Text(String(format: "%.0f fps", coordinator.fps)).font(.caption2).foregroundStyle(.secondary)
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
                .font(.caption2.weight(.semibold)).lineLimit(1)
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
            ctl(model.eblTarget != nil || eblPicking ? "scope" : "lines.measurement.horizontal") {
                if model.eblTarget != nil { model.eblTarget = nil; eblPicking = false; controller.eblPickMode = false }
                else { eblPicking = true; controller.eblPickMode = true }
            }
            ctl(model.anchorWatch.active ? "pin.circle.fill" : "pin.circle") {
                if model.anchorWatch.active {
                    model.stopAnchorWatch()
                    alarm.resetAnchor()
                } else {
                    // 演示 / 回放中不开锚更：评估与告警只在实船模式运行，开了也不会监视（审核 C-01）
                    guard model.pipelineMode == .live else { model.anchorStartError = "无法开启锚更：演示 / 回放模式下不监视，请切换到实船数据"; return }
                    // 抛锚点必须由「新鲜位置 + 新鲜艏向 + 已知尺寸」推算，缺一不可；不再用 100 m / 150 m 之类凭空默认值（审核 N-01）
                    guard let pr = model.snapshot.position, pr.fresh else { model.anchorStartError = "无法开启锚更：本船位置过期或缺失"; return }
                    guard let hr = model.snapshot.heading, hr.fresh else { model.anchorStartError = "无法开启锚更：缺少有效艏向，无法推算抛锚点"; return }
                    guard let dims = model.ownDims else { model.anchorStartError = "无法开启锚更：本船尺寸未知（请先取得 AIS 静态信息或手填）"; return }
                    guard let dp = AnchorWatch.dropPointIfHeadingKnown(lat: pr.value.latitude, lon: pr.value.longitude, headingDeg: hr.value, toBow: dims.toBow) else { return }
                    // 警戒半径默认 = toBow + 出链（上次调整值，缺省 80 m）+ 35 m 裕度（按参考天线几何，经验起点待实船标定）
                    let scope = ConnectionModel.defaultAnchorScopeMeters
                    model.anchorStartError = nil
                    model.anchorWatch = AnchorWatchConfig(active: true, anchorLat: dp.lat, anchorLon: dp.lon, scopeMeters: scope, alarmRadiusMeters: dims.toBow + scope + 35)
                    coordinator.requestNotificationAuthIfNeeded()
                }
            }
            ctl(weather.show ? "cloud.sun.fill" : "cloud.sun") { showWeather = true }
            ctl("ruler") { showBerths = true }
            ctl("map.fill") { showCharts = true }
            ctl("square.3.layers.3d") { showLayers = true }
            ctl("gearshape") { showSettings = true }
            ctl("info.circle") { showAbout = true }
            recordButton
            ctl(model.replaying ? "play.circle.fill" : "clock.arrow.circlepath") { model.library.reload(); showLogs = true }
        }
    }

    /// 「录制数据」开关：录制中显示红色，写盘失败会自动关闭并在横幅提示。
    private var recordButton: some View {
        let on = model.recorder.enabled
        return Button { model.recorder.enabled.toggle() } label: {
            Image(systemName: on ? "record.circle.fill" : "record.circle")
                .foregroundStyle(on ? Color.red : Color.primary)
                .frame(width: 44, height: 44)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel(on ? "录制数据已开启，点按关闭" : "录制数据已关闭，点按开启")
    }

    @ViewBuilder private var recordingCapsule: some View {
        if model.recorder.isWriting, let t = model.recorder.startedAt {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let sec = max(0, Int(ctx.date.timeIntervalSince(t)))
                Label(String(format: "REC %02d:%02d:%02d", sec / 3600, (sec % 3600) / 60, sec % 60), systemImage: "circle.fill")
                    .font(.caption.monospacedDigit().bold()).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Color.red, in: Capsule())
            }
        }
    }

    @ViewBuilder private var replayBanner: some View {
        if model.replaying {
            HStack(spacing: 8) {
                Image(systemName: "play.circle.fill")
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.replayLoading ? "回放 · 正在读取日志…" : (model.replayEnded ? "回放已结束" : "回放 \(String(format: "%g×", model.replaySpeed))\(model.replayPaused ? " · 已暂停" : "")") + (model.replayLoading ? "" : (model.replayUTC.map { " · " + LogsReplayView.clock($0) } ?? "")))
                        .font(.caption.weight(.bold))
                    Text(model.replayTitle + " ｜ 实时源已暂停，画面非实时").font(.caption2).lineLimit(1)
                }
                Spacer()
                Button("日志") { showLogs = true }.buttonStyle(.bordered).controlSize(.mini)
                Button("停止") { model.stopReplay() }.buttonStyle(.borderedProminent).controlSize(.mini)
            }
            .foregroundStyle(.black)
            .padding(8).background(Color.orange, in: RoundedRectangle(cornerRadius: 8))
        } else if let n = model.replayNotice {
            Text(n).font(.caption.weight(.semibold)).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        }
    }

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
        .padding(10).frame(maxWidth: 560).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10)).padding(.bottom, 44)
    }
}
