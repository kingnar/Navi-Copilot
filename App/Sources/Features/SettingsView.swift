import SwiftUI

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
            Section("海图") {
                Picker("朝向", selection: $settings.orientation) { ForEach(OrientationMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                Toggle("跟随本船", isOn: $settings.follow)
            }
        }
    }
}
