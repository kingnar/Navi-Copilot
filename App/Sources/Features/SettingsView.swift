import SwiftUI
import NaviCore
@preconcurrency import MapLibre

struct SettingsView: View {
    @Bindable var settings: AppSettings
    @Bindable var alarm: BerthAlarm
    @Bindable var display: DisplayPrefs
    let model: ConnectionModel
    @AppStorage("ownDimsMode") private var dimsMode = FieldMode.auto.rawValue
    @State private var showQuickOwn = false
    static func sourceNote(_ s: ProfileSource) -> String {
        switch s {
        case .ais: "来源：本船 AIS / $--SSD 静态（本次连接）。"
        case .cached: "来源：该 MMSI 历史档案秒级恢复，等待本次报告刷新。"
        case .manual: "当前使用手填备选值（自动数据到达时仍不会覆盖手填底稿）。"
        case .default: "实船尚未收到 AIS 静态且未填备选：已停用假尺寸（仅演示船用默认 190×32 m）。"
        }
    }
    private func dimRow(_ title: String, _ key: String, _ def: Double) -> some View {
        DimRow(title: title, key: key, def: def)
    }
    var body: some View {
        Form {
            Picker("显示模式", selection: $settings.themeChoice) { ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
            if settings.theme != .day {
                Section("夜间亮度") {
                    HStack { Image(systemName: "moon.fill").font(.caption); Slider(value: $settings.dimLevel, in: 0.15...1); Image(systemName: "sun.max.fill").font(.caption) }
                    Text("夜晚 / 红光模式在整个画面上叠一层调光（含底图、控件与弹出页）：夜晚去蓝压暗，红光只留红色。按驾驶台实际灯光调到刚好看清为止。").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("单位") {
                Picker("距离", selection: $settings.distance) { ForEach(DistanceUnit.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                Picker("速度", selection: $settings.speed) { ForEach(SpeedUnit.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            }
            Section("缓存") {
                Picker("环境缓存上限", selection: $settings.cacheMB) { ForEach([0, 50, 200, 500], id: \.self) { Text($0 == 0 ? "关闭" : "\($0) MB").tag($0) } }
                    .onChange(of: settings.cacheMB) { applyCache(settings.cacheMB) }
                Button("清除缓存", role: .destructive) { MLNOfflineStorage.shared.clearAmbientCache { _ in } }
                Text("只缓存浏览过的瓦片并遵守服务器缓存头；OSM 等禁止离线包的源不会被批量预取。").font(.caption).foregroundStyle(.secondary)
            }
            Section("本船（天线到船体四边的距离，米）") {
                Picker("船长×船宽取值", selection: $dimsMode) {
                    Text("自动（AIS 优先）").tag(FieldMode.auto.rawValue)
                    Text("锁定手填").tag(FieldMode.manual.rawValue)
                }.pickerStyle(.segmented)
                if dimsMode == FieldMode.manual.rawValue {
                    dimRow("距船首", "dimBow", 120); dimRow("距船尾", "dimStern", 70)
                    dimRow("距左舷", "dimPort", 16); dimRow("距右舷", "dimStbd", 16)
                } else {
                    let p = model.profile, d = p.dims
                    if let eff = p.effectiveDims {
                        LabeledContent("船长 × 船宽") { Text(String(format: "%.0f × %.0f m", eff.length, eff.beam)).monospacedDigit() }
                    } else {
                        LabeledContent("船长 × 船宽") { Text("等待实船静态").foregroundStyle(.orange) }
                    }
                    LabeledContent("天线距 首 / 尾 / 左 / 右") { Text(String(format: "%.0f / %.0f / %.0f / %.0f m", d.toBow, d.toStern, d.toPort, d.toStarboard)).monospacedDigit() }
                    if let dr = p.draught { LabeledContent("吃水") { Text(String(format: "%.1f m", dr)).monospacedDigit() } }
                    Text(Self.sourceNote(p.dimsSource)).font(.caption).foregroundStyle(p.dimsSource == .ais ? Color.secondary : Color.orange)
                    ForEach(p.issues, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
                }
                Button("打开分项备选、双天线偏移与传感器设置") { showQuickOwn = true }
            }
            Section("数据链路延迟") {
                DelayRow()
                Text("设备到 App 的固定延迟（秒，默认 0）。观测时刻 = 到达时刻 − 延迟，用于靠泊与融合；VDO 另按报文 UTC 秒戳自动估时龄（回放时不用）。需实船对时后才能填准。").font(.caption).foregroundStyle(.secondary)
            }
            Section("本船图形（艏向线 / 航迹矢量 / 首中尾矢量）") {
                Picker("矢量时间", selection: $display.vectorMinutes) {
                    ForEach(OwnShipDisplayPrefs.minuteChoices, id: \.self) { Text("\(Int($0)) 分钟").tag($0) }
                }
                Toggle("强制直线矢量", isOn: $display.straightVector)
                Toggle("显示艏向线（直达视口边缘）", isOn: $display.showHeadingLine)
                Picker("侧艏向线", selection: $display.sideHeadingDeg) {
                    Text("关").tag(0); Text("±3°").tag(3); Text("±5°").tag(5); Text("±10°").tag(10)
                }
                Picker("船中横线", selection: $display.beamLineMode) {
                    Text("自动（助泊开）").tag("auto"); Text("开").tag("on"); Text("关").tag("off")
                }
                Picker("首中尾矢量样式", selection: $display.bodyVectorStyle) {
                    Text("正交分量（靠泊推荐）").tag(BodyVectorStyle.orthogonalComponents)
                    Text("弯曲预测弧").tag(BodyVectorStyle.curvedPaths)
                }
                Picker("历史航迹样式", selection: $display.trackStyle) {
                    ForEach(TrackStyle.allCases) { Text($0.title).tag($0) }
                }
                Toggle("时间刻度", isOn: $display.showTicks)
                Toggle("预测船体轮廓（最多 4 艘）", isOn: $display.showPredOutlines)
                if display.showPredOutlines {
                    Picker("预测轮廓时长", selection: $display.predHorizonSeconds) {
                        Text("1 分钟").tag(60.0); Text("2 分钟").tag(120.0); Text("3 分钟").tag(180.0); Text("6 分钟").tag(360.0)
                    }
                }
                Toggle("海图帧间平滑外推（≤ 2.5 s）", isOn: $display.smoothExtrapolate)
                Picker("预测校核时长", selection: $display.checkHorizon) {
                    Text("15 秒").tag(15.0); Text("30 秒").tag(30.0); Text("60 秒").tag(60.0)
                }
                Toggle("扫海宽度（Swept Path 包络线）", isOn: $display.showSweptPath)
                Toggle("AIS 目标使用相对本船矢量", isOn: $display.aisRelativeVectors)
                Picker("靠泊关键点", selection: $display.keyPointMode) {
                    Text("15% 船肩点（推荐）").tag(KeyPointMode.shoulder15)
                    Text("矩形四角").tag(KeyPointMode.corners)
                }
                Picker("本船等距圈", selection: $display.rangeRingStepMeters) {
                    Text("关").tag(0.0)
                    Text("200 m").tag(200.0)
                    Text("0.25 nm").tag(463.0)
                    Text("0.5 nm").tag(926.0)
                    Text("1.0 nm").tag(1852.0)
                }
                if display.rangeRingStepMeters > 0 {
                    Stepper("等距圈数量：\(display.rangeRingCount) 圈", value: $display.rangeRingCount, in: 1...8)
                }
                HStack {
                    Button("机动预设") { display.applyManeuverPreset() }.buttonStyle(.bordered)
                    Button("过境预设") { display.applyTransitPreset() }.buttonStyle(.bordered)
                }
                Text("艏向线以恒定实线延伸至视口边缘；对地航迹矢量按 ROT（τ=3 s 平滑）弯曲并随矢量时间缩放。助泊模式默认显示船首/船中/船尾正交速度分量矢量（含平行横移与纵向前进/后退）。海图平滑外推不影响靠泊仪表数字与碰撞告警。").font(.caption).foregroundStyle(.secondary)
            }
            Section("靠泊告警") {
                Toggle("危险级声音", isOn: $alarm.enabled)
                Toggle("ROT 声音（转首时按节拍响，右转高音、左转低音）", isOn: $alarm.rotSound)
                Button { alarm.preview() } label: { Label("试听告警声（响 3 声）", systemImage: "speaker.wave.2") }
                if let st = alarm.lastSoundStatus { Text(st).font(.caption.monospacedDigit()).foregroundStyle(st.hasPrefix("已发声") ? .green : .red) }
                Text(alarm.lowVolume ? "当前系统音量低于 20%，上船前请调高。" : "试听走与真实告警相同的音频通道：静音键拨到静音也应听到；放着音乐时音乐会被压低。")
                    .font(.caption).foregroundStyle(alarm.lowVolume ? .orange : .secondary)
                Text("声音只作辅助，不替代目视与正规瞭望；设备静音键下仍会响，须在仪表上点「确认」才能静音。").font(.caption).foregroundStyle(.secondary)
            }
            Section("海图") {
                Picker("朝向", selection: $settings.orientation) { ForEach(OrientationMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                Toggle("跟随本船", isOn: $settings.follow)
            }
        }
        .sheet(isPresented: $showQuickOwn) { OwnShipQuickSheet(model: model) }
    }

    private func applyCache(_ mb: Int) { MLNOfflineStorage.shared.setMaximumAmbientCacheSize(UInt(mb) * 1_048_576) { _ in } }
}

private struct DimRow: View {
    let title: String, key: String, def: Double
    @AppStorage private var v: Double
    init(title: String, key: String, def: Double) { self.title = title; self.key = key; self.def = def; _v = AppStorage(wrappedValue: def, key) }
    var body: some View { Stepper(value: $v, in: 0...400, step: 1) { HStack { Text(title); Spacer(); Text(String(format: "%.0f m", v)).monospacedDigit() } } }
}

private struct DelayRow: View {
    @AppStorage("linkDelaySec") private var v: Double = 0
    var body: some View { Stepper(value: $v, in: 0...5, step: 0.1) { HStack { Text("固定延迟"); Spacer(); Text(String(format: "%.1f s", v)).monospacedDigit() } } }
}
