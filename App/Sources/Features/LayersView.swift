import SwiftUI
import NaviCore
import UniformTypeIdentifiers

/// 在线海图目录 + 自定义瓦片服务器。
struct LayersView: View {
    let store: TileLayerStore
    let controller: MapController
    let userAgent: String
    @Bindable var settings: AppSettings
    @State private var keyDraft: [String: String] = [:]
    @State private var probe: [String: TileProbeResult] = [:]
    @State private var probing: Set<String> = []
    @State private var showCustom = false
    @State private var editing: ActiveLayer?
    @State private var pendingDelete: TileSourceSpec?
    @State private var showImporter = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("船上连接引航插头的 WiFi 时通常没有互联网，在线图层不可用；泊位线请在岸上联网时画好并存入泊位库。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("底图（单选：选一个，其余自动关闭）") {
                    BaseStylePicker(settings: settings, store: store)
                    ForEach(TileCatalog.all.filter(\.isBase)) { row($0, base: true) }
                    ForEach(store.layers.filter { $0.isCustom && $0.isBase }) { l in
                        row(CatalogEntry(spec: l.spec, group: .builtin, termsVerified: false, offlineAllowed: false, coverage: "自定义", note: l.spec.urlTemplate, isBase: true), custom: true, base: true)
                    }
                }
                Section("叠加层（可多选，叠在底图上：注记、航标、水深、海图等）") {
                    ForEach(TileCatalog.all.filter { !$0.isBase }) { row($0) }
                    ForEach(store.layers.filter { $0.isCustom && !$0.isBase }) { l in
                        row(CatalogEntry(spec: l.spec, group: .builtin, termsVerified: false, offlineAllowed: false, coverage: "自定义", note: l.spec.urlTemplate), custom: true)
                    }
                    Button("添加自定义源…") { showCustom = true }
                    Button("导入 MBTiles 文件…") { showImporter = true }
                    if let e = importError { Text(e).font(.caption).foregroundStyle(.red) }
                }
            }
            .navigationTitle("海图图层")
            .onChange(of: store.layers) { refresh() }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data]) { r in
                switch r {
                case .success(let u):
                    do { try store.importMBTiles(from: u); importError = nil; refresh() }
                    catch MBTilesError.vectorNotSupported { importError = "暂不支持矢量 MBTiles（pbf）" }
                    catch MBTilesError.notMBTiles { importError = "不是有效的 MBTiles 文件（缺少 tiles 表）" }
                    catch { importError = "导入失败：\(error.localizedDescription)" }
                case .failure(let e): importError = e.localizedDescription
                }
            }
            .sheet(isPresented: $showCustom) { CustomSourceForm(store: store, probeFn: runProbe) }
            .sheet(item: $editing) { l in CustomSourceForm(store: store, probeFn: runProbe, editing: l) }
            .confirmationDialog("删除自定义源「\(pendingDelete?.name ?? "")」？", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
                Button("删除", role: .destructive) { if let s = pendingDelete { store.removeCustom(s) }; pendingDelete = nil }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: { Text("删除后需要重新添加；MBTiles 文件也会一并删除。") }
        }
    }

    @ViewBuilder
    private func row(_ e: CatalogEntry, custom: Bool = false, base: Bool = false) -> some View {
        let id = e.spec.id
        VStack(alignment: .leading, spacing: 6) {
            let header = VStack(alignment: .leading, spacing: 2) {
                Text(e.spec.name)
                Text("\(e.coverage)｜\(e.termsVerified ? "条款已核对" : "条款待核实")｜\(e.offlineAllowed ? "可离线" : "不可离线")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if base {
                Button { if !store.isOn(id) { store.selectBase(e.spec, custom: custom) } } label: {
                    HStack {
                        Image(systemName: store.isOn(id) ? "largecircle.fill.circle" : "circle").foregroundStyle(store.isOn(id) ? Color.accentColor : .secondary)
                        header.foregroundStyle(.primary)
                        Spacer()
                    }
                }.buttonStyle(.plain)
            } else {
                Toggle(isOn: Binding(get: { store.isOn(id) }, set: { _ in store.toggleOverlay(e.spec, custom: custom) })) { header }
            }
            if e.spec.urlTemplate.contains("{key}") {
                SecureField("密钥（存入 Keychain）", text: Binding(
                    get: { keyDraft[id] ?? (store.key(for: id) == nil ? "" : "••••••") },
                    set: { keyDraft[id] = $0; if !$0.hasPrefix("•") { store.setKey($0, for: id); refresh() } }))
                    .textFieldStyle(.roundedBorder)
            }
            if let err = store.errors[id] { Text(err).font(.caption).foregroundStyle(.red) }
            if custom {
                Toggle("作为底图（与其他底图互斥）", isOn: Binding(get: { base }, set: { store.setCustomRole(id, base: $0) })).font(.caption)
            }
            if store.isOn(id) {
                HStack {
                    Text("透明度").font(.caption)
                    Slider(value: Binding(get: { store.layers.first { $0.id == id }?.spec.opacity ?? 1 }, set: { store.setOpacity(id, $0) }), in: 0.1...1)
                }
                HStack {
                    Button(probing.contains(id) ? "测试中…" : "测试当前视野") { Task { await runProbe(e.spec) } }
                        .buttonStyle(.bordered).disabled(probing.contains(id))
                }
                if let r = probe[id] { probeView(r) }
            }
            if custom {
                HStack {
                    if !e.spec.urlTemplate.hasPrefix(MBTilesLibrary.scheme) {
                        Button("编辑") { editing = store.layers.first { $0.id == id } }.buttonStyle(.bordered)
                    }
                    Button("删除", role: .destructive) { pendingDelete = e.spec }.buttonStyle(.bordered)
                }
                .font(.caption)
            }
            Text(e.note).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func probeView(_ r: TileProbeResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(r.message).font(.caption)
            Text("HTTP \(r.status.map(String.init) ?? "—")｜\(r.millis) ms｜\(r.contentType ?? "—")｜\(r.bytes) B").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            if let d = r.image, let ui = UIImage(data: d) { Image(uiImage: ui).resizable().frame(width: 128, height: 128).border(.secondary) }
        }
    }

    private func refresh() { controller.setTileLayers(store.resolved()) }

    @discardableResult
    private func runProbe(_ spec: TileSourceSpec) async -> TileProbeResult {
        probing.insert(spec.id); defer { probing.remove(spec.id) }
        let c = controller.centerAndZoom ?? (31.2, 121.5, 10)
        let r = await TileProbe.run(spec, key: store.key(for: spec.id), lat: c.lat, lon: c.lon, zoom: c.zoom, userAgent: userAgent)
        probe[spec.id] = r
        return r
    }
}

struct CustomSourceForm: View {
    let store: TileLayerStore
    let probeFn: (TileSourceSpec) async -> TileProbeResult
    var editing: ActiveLayer?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var url: String
    @State private var key = ""
    @State private var minZ: Int
    @State private var maxZ: Int
    @State private var proj: TileProjection
    @State private var result: TileProbeResult?
    @State private var arcgisNote: String?
    @State private var arcgisBusy = false
    @State private var wmsLayers = ""
    @State private var wms130 = true
    @State private var wmsNote: String?
    @State private var asBase: Bool

    init(store: TileLayerStore, probeFn: @escaping (TileSourceSpec) async -> TileProbeResult, editing: ActiveLayer? = nil) {
        self.store = store; self.probeFn = probeFn; self.editing = editing
        _name = State(initialValue: editing?.spec.name ?? "")
        _url = State(initialValue: editing?.spec.urlTemplate ?? "")
        _minZ = State(initialValue: editing?.spec.minZoom ?? 0)
        _maxZ = State(initialValue: editing?.spec.maxZoom ?? 18)
        _proj = State(initialValue: editing?.spec.projection ?? .webMercator)
        _asBase = State(initialValue: editing?.isBase ?? false)
    }

    /// 编辑时沿用原 id（改名不会变成另一个源，密钥也跟着原 id）；其余字段（透明度、署名、UA、Referer）保留。
    private var spec: TileSourceSpec {
        var sp = editing?.spec ?? TileSourceSpec(id: "custom-" + (name.isEmpty ? "x" : name), name: "", urlTemplate: "")
        if editing == nil { sp.id = "custom-" + (name.isEmpty ? "x" : name) }
        sp.name = name.isEmpty ? "自定义" : name
        sp.urlTemplate = url; sp.projection = proj; sp.minZoom = minZ; sp.maxZoom = maxZ
        return sp
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("名称", text: $name)
                TextField("URL 模板，如 https://…/{z}/{x}/{y}.png", text: $url, axis: .vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("占位符：{z} {x} {y} {-y} {s} {q} {key} {bbox}。公网源必须 HTTPS；高德 / 腾讯 / 百度域名会被拒绝（坐标偏移）。").font(.caption).foregroundStyle(.secondary)
                if url.contains("{key}") { SecureField("密钥（存入 Keychain）", text: $key) }
                Button(arcgisBusy ? "读取中…" : "粘贴的是 ArcGIS MapServer？读取切片方案") { Task { await loadArcGIS() } }
                    .disabled(url.isEmpty || arcgisBusy)
                if let n = arcgisNote { Text(n).font(.caption).foregroundStyle(n.hasPrefix("已") ? Color.green : Color.red) }
                DisclosureGroup("WMS 服务（在上方填服务地址）") {
                    TextField("图层名，逗号分隔", text: $wmsLayers).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("版本", selection: $wms130) { Text("1.3.0").tag(true); Text("1.1.1").tag(false) }.pickerStyle(.segmented)
                    Button("生成 GetMap 模板") {
                        do { url = try WMSBuilder.template(base: url, layers: wmsLayers, version: wms130 ? "1.3.0" : "1.1.1"); proj = .webMercator; wmsNote = "已生成（固定 EPSG:3857）" }
                        catch WMSError.noLayers { wmsNote = "请填写图层名" }
                        catch { wmsNote = "服务地址无效" }
                    }
                    if let n = wmsNote { Text(n).font(.caption).foregroundStyle(n.hasPrefix("已") ? Color.green : Color.red) }
                }
                Toggle("作为底图（与其他底图互斥；关闭 = 叠加层）", isOn: $asBase)
                Stepper("最小级别 \(minZ)", value: $minZ, in: 0...22)
                Stepper("最大级别 \(maxZ)", value: $maxZ, in: 0...22)
                Picker("投影", selection: $proj) {
                    Text("Web 墨卡托 3857").tag(TileProjection.webMercator)
                    Text("椭球墨卡托 3395").tag(TileProjection.mercator3395)
                    Text("ArcGIS 经纬度 4326").tag(TileProjection.geographic4326)
                }
                if proj != .webMercator { Text("选错投影会让海图整体偏移（31°N 处约 10 nm）。非 3857 源由本机重采样后显示，缩放较慢。").font(.caption).foregroundStyle(.orange) }
                Button("测试当前视野") { Task { if !key.isEmpty { store.setKey(key, for: spec.id) }; result = await probeFn(spec) } }
                if let r = result { Text(r.message).font(.caption); if let d = r.image, let ui = UIImage(data: d) { Image(uiImage: ui).resizable().frame(width: 128, height: 128) } }
            }
            .navigationTitle(editing == nil ? "自定义源" : "编辑自定义源")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { if !key.isEmpty { store.setKey(key, for: spec.id) }; store.upsertCustom(spec, isBase: asBase); dismiss() }.disabled(url.isEmpty)
                }
            }
        }
    }

    @MainActor
    private func loadArcGIS() async {
        arcgisBusy = true; defer { arcgisBusy = false }
        guard let u = ArcGISService.infoURL(url), u.scheme == "https" || TileTemplate.isLocalHost(u.host ?? "") else {
            arcgisNote = "地址无效，或不是 HTTPS（公网源必须 HTTPS）"; return
        }
        var r = URLRequest(url: u); r.setValue(NaviUserAgent.value, forHTTPHeaderField: "User-Agent"); r.timeoutInterval = 15
        do {
            let (d, resp) = try await URLSession.shared.data(for: r)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { arcgisNote = "服务返回 HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)"; return }
            let spec = try ArcGISService.parse(baseURL: url, json: d)
            url = spec.urlTemplate; proj = spec.projection; minZ = spec.minZoom; maxZ = spec.maxZoom
            if name.isEmpty { name = spec.name }
            arcgisNote = "已读取：\(spec.projection.rawValue)，级别 \(spec.minZoom)–\(spec.maxZoom)"
        } catch let e as ArcGISError {
            switch e {
            case .notCached: arcgisNote = "该服务没有预切片缓存（动态服务），暂不支持"
            case .unsupportedSpatialReference(let w): arcgisNote = "不支持的坐标系 wkid \(w)"
            case .unsupportedOrigin, .levelMismatch: arcgisNote = "切片方案不是标准全球方案（原点或级别编号不符），暂不支持"
            case .notJSON, .invalidURL: arcgisNote = "返回内容不是 ArcGIS 服务信息"
            }
        } catch { arcgisNote = "读取失败：\(error.localizedDescription)" }
    }
}
