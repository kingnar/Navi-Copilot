import SwiftUI
import NaviCore
@preconcurrency import MapLibre

struct SettingsView: View {
    @Bindable var settings: AppSettings
    @Bindable var alarm: BerthAlarm
    @Bindable var display: DisplayPrefs
    let model: ConnectionModel
    @AppStorage("ownProfileMode") private var profileMode = ProfileMode.auto.rawValue
    static func sourceNote(_ s: ProfileSource) -> String {
        switch s {
        case .ais: "来源：本船 AIS 静态报告（本次连接）。"
        case .cached: "来源：该 MMSI 上次收到的 AIS 缓存，等待本次报告。"
        case .manual: "尚未收到 AIS 静态报告，暂用手填值。"
        case .default: "尚未收到 AIS 静态报告，也没手填过：当前是演示船默认值，不是实船数据！"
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
                Picker("取值方式", selection: $profileMode) {
                    Text("自动（AIS）").tag(ProfileMode.auto.rawValue)
                    Text("手动").tag(ProfileMode.manual.rawValue)
                }.pickerStyle(.segmented)
                if profileMode == ProfileMode.manual.rawValue {
                    dimRow("距船首", "dimBow", 120); dimRow("距船尾", "dimStern", 70)
                    dimRow("距左舷", "dimPort", 16); dimRow("距右舷", "dimStbd", 16)
                    Text("手动模式：只用上面的手填值，不受 AIS 静态报告影响；吃水在「潮汐 → 富余水深」里填。靠泊关键点由此推算，上船前务必改成实船数据。").font(.caption).foregroundStyle(.orange)
                } else {
                    let p = model.profile, d = p.dims
                    LabeledContent("船长 × 船宽") { Text(String(format: "%.0f × %.0f m", d.length, d.beam)).monospacedDigit() }
                    LabeledContent("天线距 首 / 尾 / 左 / 右") { Text(String(format: "%.0f / %.0f / %.0f / %.0f m", d.toBow, d.toStern, d.toPort, d.toStarboard)).monospacedDigit() }
                    if let dr = p.draught { LabeledContent("吃水") { Text(String(format: "%.1f m", dr)).monospacedDigit() } }
                    Text(Self.sourceNote(p.dimsSource)).font(.caption).foregroundStyle(p.dimsSource == .ais ? Color.secondary : Color.orange)
                    ForEach(p.issues, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
                    Text("自动模式：插上插头收到船上 AIS 的静态报告后自动取用，手填值保留不被覆盖；取不到或不对时切到「手动」。").font(.caption).foregroundStyle(.secondary)
                }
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
                Toggle("显示艏向线（固定 2 海里）", isOn: $display.showHeadingLine)
                Picker("侧艏向线", selection: $display.sideHeadingDeg) {
                    Text("关").tag(0); Text("±3°").tag(3); Text("±5°").tag(5); Text("±10°").tag(10)
                }
                Picker("船中横线", selection: $display.beamLineMode) {
                    Text("自动（助泊开）").tag("auto"); Text("开").tag("on"); Text("关").tag("off")
                }
                Toggle("时间刻度", isOn: $display.showTicks)
                Picker("预测校核时长", selection: $display.checkHorizon) {
                    Text("15 秒").tag(15.0); Text("30 秒").tag(30.0); Text("60 秒").tag(60.0)
                }
                Text("航迹矢量与艏向线从船中（有尺寸与艏向时）画出，线长 = 所选分钟数的航程，严格与速度成正比。|ROT| ≥ 2°/分钟且 ROT 时龄 ≤ 15 秒时矢量按 ROT 弯曲（实线最多转 90°，其后淡点至 135°），否则画直线。助泊模式有旋转趋势时，船首 / 船中 / 船尾各画一条预测弧线（每秒刷新）。阈值与比例均未经实录标定。").font(.caption).foregroundStyle(.secondary)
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
