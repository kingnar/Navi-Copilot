import SwiftUI

/// 底图选择（只在「海图图层」页）：离线 / OpenFreeMap / Open Waters（两个样式可同时选）/ MapTiler（8 项，可保存）。
/// 与目录里的栅格底图（OSM、天地图影像、自定义底图）互斥：选这里任何一项都会关掉栅格底图。
struct BaseStylePicker: View {
    @Bindable var settings: AppSettings
    let store: TileLayerStore
    @State private var keyDraft = ""
    @State private var mapDraft: MapTilerMap = .satellite
    @State private var customDraft = ""
    @State private var showKey = false
    @State private var saved: String?
    @State private var loaded = false

    private func selected(_ b: BaseStyle) -> Bool { store.baseLayer == nil && settings.baseStyle == b }

    var body: some View {
        ForEach(BaseStyle.allCases) { b in
            Button {
                store.clearBase()
                settings.baseStyle = b
            } label: {
                HStack {
                    Image(systemName: selected(b) ? "largecircle.fill.circle" : "circle").foregroundStyle(selected(b) ? Color.accentColor : .secondary)
                    Text(b.title).foregroundStyle(.primary)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            if selected(b) && b == .openWaters { openWaters }
            if selected(b) && b == .mapTiler { mapTiler }
        }
        if store.baseLayer == nil && settings.baseStyle != .offline {
            Text("在线矢量底图需要联网，船上连插头 WiFi 时不可用；夜间 / 暮色红光模式暂不作用于在线底图，夜航请用离线底图。").font(.caption).foregroundStyle(.orange)
        }
        if let n = settings.styleNote { Text(n).font(.caption).foregroundStyle(.red) }
    }

    @ViewBuilder private var openWaters: some View {
        Toggle("Seamap（陆地 + 海标）", isOn: $settings.owSeamap)
        Toggle("Seascape（水深）", isOn: $settings.owSeascape)
        Text("两者可同时打开，也可只开其一（至少保留一个）。Open Waters 明示：仅供查看，不得用于航行；海标可能缺失或过时，水深未归算到海图基准面、不含潮位。不要用它判断水深或计算富余水深。")
            .font(.caption).foregroundStyle(.red)
    }

    @ViewBuilder private var mapTiler: some View {
        HStack {
            Group { if showKey { TextField("API 密钥", text: $keyDraft) } else { SecureField("API 密钥", text: $keyDraft) } }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button { showKey.toggle() } label: { Image(systemName: showKey ? "eye.slash" : "eye") }.buttonStyle(.plain)
        }
        if MapTilerKey.saved == nil { Text("尚未保存密钥：保存前地图仍显示离线底图。").font(.caption).foregroundStyle(.orange) }
        Text("密钥来自 maptiler.com 的 Account → API keys，只存本机 Keychain。").font(.caption).foregroundStyle(.secondary)
        Picker("地图", selection: $mapDraft) { ForEach(MapTilerMap.allCases) { Text($0.title).tag($0) } }
            .pickerStyle(.inline).labelsHidden()
        if mapDraft == .custom {
            TextField("自定义地图 ID，或 api.maptiler.com 的样式地址", text: $customDraft)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        HStack {
            Button("保存") { save() }.buttonStyle(.borderedProminent).disabled(keyDraft.isEmpty)
            Button("删除密钥", role: .destructive) { Keychain.set("", for: MapTilerKey.account); keyDraft = ""; saved = "已删除密钥"; settings.mtRevision += 1 }
                .buttonStyle(.bordered).disabled(MapTilerKey.saved == nil && keyDraft.isEmpty)
        }
        if let s = saved { Text(s).font(.caption).foregroundStyle(s.hasPrefix("已") ? Color.green : Color.red) }
        Text("样式 ID 取自 MapTiler 官方清单，尚未用真实密钥实测；MapTiler 条款未核对【待核实】。Vector 项用 OpenFreeMap 的图层样式 + MapTiler 矢量瓦片，同样未实测。")
            .font(.caption2).foregroundStyle(.secondary)
            .onAppear { if !loaded { loaded = true; mapDraft = settings.mtMap; customDraft = settings.mtCustom; keyDraft = MapTilerKey.saved ?? "" } }
    }

    private func save() {
        if mapDraft == .custom, MapTilerKey.customURL(customDraft, key: "x") == nil {
            saved = "自定义地图无效：只接受纯 ID（字母数字 - _）或 api.maptiler.com / api.maptiler.eu 的 https 样式地址"; return
        }
        Keychain.set(keyDraft, for: MapTilerKey.account)
        settings.mtMap = mapDraft; settings.mtCustom = customDraft
        settings.styleNote = nil
        settings.mtRevision += 1
        saved = "已保存（\(mapDraft.title)），底图切换中"
    }
}
