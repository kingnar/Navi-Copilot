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
            Section("海图") {
                Picker("朝向", selection: $settings.orientation) { ForEach(OrientationMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                Toggle("跟随本船", isOn: $settings.follow)
            }
        }
    }
}
