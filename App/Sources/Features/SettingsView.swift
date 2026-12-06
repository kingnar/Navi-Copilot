import SwiftUI
@preconcurrency import MapLibre

struct SettingsView: View {
    @Bindable var settings: AppSettings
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
                if let n = settings.styleNote { Text(n).font(.caption).foregroundStyle(.red) }
            }
            Section("缓存") {
                Picker("环境缓存上限", selection: $settings.cacheMB) { ForEach([0, 50, 200, 500], id: \.self) { Text($0 == 0 ? "关闭" : "\($0) MB").tag($0) } }
                    .onChange(of: settings.cacheMB) { applyCache(settings.cacheMB) }
                Button("清除缓存", role: .destructive) { MLNOfflineStorage.shared.clearAmbientCache { _ in } }
                Text("只缓存浏览过的瓦片并遵守服务器缓存头；OSM 等禁止离线包的源不会被批量预取。").font(.caption).foregroundStyle(.secondary)
            }
            Section("海图") {
                Picker("朝向", selection: $settings.orientation) { ForEach(OrientationMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                Toggle("跟随本船", isOn: $settings.follow)
            }
        }
    }

    private func applyCache(_ mb: Int) { MLNOfflineStorage.shared.setMaximumAmbientCacheSize(UInt(mb) * 1_048_576) { _ in } }
}
