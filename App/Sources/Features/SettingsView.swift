import SwiftUI
@preconcurrency import MapLibre

struct SettingsView: View {
    @Bindable var settings: AppSettings
    @Bindable var alarm: BerthAlarm
    private func dimRow(_ title: String, _ key: String, _ def: Double) -> some View {
        DimRow(title: title, key: key, def: def)
    }
    var body: some View {
        Form {
            Picker("主题", selection: $settings.theme) { ForEach(ThemeMode.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
            Section("单位") {
                Picker("距离", selection: $settings.distance) { ForEach(DistanceUnit.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                Picker("速度", selection: $settings.speed) { ForEach(SpeedUnit.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            }
            Section("底图样式") {
                Picker("底图", selection: $settings.baseStyle) { ForEach(BaseStyle.allCases) { Text($0.title).tag($0) } }
                if settings.baseStyle != .offline {
                    Text("在线矢量底图需要联网，船上连插头 WiFi 时不可用；夜间 / 暮色红光模式暂不作用于在线底图，夜航请用离线底图。").font(.caption).foregroundStyle(.orange)
                }
                if settings.baseStyle.notForNavigation {
                    Text("Open Waters 明示：仅供查看，不得用于航行；海标可能缺失或过时，水深未归算到海图基准面、不含潮位。不要用它判断水深或计算富余水深。").font(.caption).foregroundStyle(.red)
                }
                if let n = settings.styleNote { Text(n).font(.caption).foregroundStyle(.red) }
            }
            Section("缓存") {
                Picker("环境缓存上限", selection: $settings.cacheMB) { ForEach([0, 50, 200, 500], id: \.self) { Text($0 == 0 ? "关闭" : "\($0) MB").tag($0) } }
                    .onChange(of: settings.cacheMB) { applyCache(settings.cacheMB) }
                Button("清除缓存", role: .destructive) { MLNOfflineStorage.shared.clearAmbientCache { _ in } }
                Text("只缓存浏览过的瓦片并遵守服务器缓存头；OSM 等禁止离线包的源不会被批量预取。").font(.caption).foregroundStyle(.secondary)
            }
            Section("本船（天线到船体四边的距离，米）") {
                dimRow("距船首", "dimBow", 120); dimRow("距船尾", "dimStern", 70)
                dimRow("距左舷", "dimPort", 16); dimRow("距右舷", "dimStbd", 16)
                Text("靠泊关键点由此推算；默认值为演示船，上船前务必改成实船数据。").font(.caption).foregroundStyle(.orange)
            }
            Section("数据链路延迟") {
                DelayRow()
                Text("设备到 App 的固定延迟（秒，默认 0）。观测时刻 = 到达时刻 − 延迟，用于靠泊与融合；VDO 另按报文 UTC 秒戳自动估时龄（回放时不用）。需实船对时后才能填准。").font(.caption).foregroundStyle(.secondary)
            }
            Section("靠泊告警") {
                Toggle("危险级声音", isOn: $alarm.enabled)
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
