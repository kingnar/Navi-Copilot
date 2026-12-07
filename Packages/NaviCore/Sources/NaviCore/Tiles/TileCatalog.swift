import Foundation

public enum CatalogGroup: String, Sendable, Codable { case builtin, userKey }

/// 目录条目。准入门槛（SPEC / docs/spec/TILE_SOURCES.md）：URL、请求头、署名、配额、离线许可、是否允许 App 调用，逐项核实过才进 `builtin`。
public struct CatalogEntry: Sendable, Equatable, Identifiable, Codable {
    public var id: String { spec.id }
    public var spec: TileSourceSpec
    public var group: CatalogGroup
    /// 条款是否已逐项核实（false 的只能放 `userKey` 组并明示）。
    public var termsVerified: Bool
    public var offlineAllowed: Bool
    public var coverage: String
    public var note: String

    public init(spec: TileSourceSpec, group: CatalogGroup, termsVerified: Bool, offlineAllowed: Bool, coverage: String, note: String) {
        self.spec = spec; self.group = group; self.termsVerified = termsVerified
        self.offlineAllowed = offlineAllowed; self.coverage = coverage; self.note = note
    }
}

public enum TileCatalog {
    public static let all: [CatalogEntry] = [
        CatalogEntry(
            spec: TileSourceSpec(id: "osm", name: "OpenStreetMap 标准",
                                 urlTemplate: "https://tile.openstreetmap.org/{z}/{x}/{y}.png", maxZoom: 19,
                                 attribution: "© OpenStreetMap contributors"),
            group: .builtin, termsVerified: true, offlineAllowed: false, coverage: "全球",
            note: "OSMF 瓦片政策（2026-12-06 核对）：须 HTTPS、稳定且可识别的 User-Agent；署名常显；遵守缓存头；禁止批量预取与离线包。"),
        CatalogEntry(
            spec: TileSourceSpec(id: "noaa-enc",
                                 name: "NOAA 电子海图（美国水域）",
                                 urlTemplate: "https://gis.charttools.noaa.gov/arcgis/rest/services/MCS/ENCOnline/MapServer/exts/MaritimeChartService/MapServer/export?bbox={bbox}&bboxSR=3857&imageSR=3857&size=256,256&format=png32&transparent=true&f=image",
                                 maxZoom: 18, attribution: "NOAA Office of Coast Survey"),
            group: .builtin, termsVerified: true, offlineAllowed: false, coverage: "美国",
            note: "NOAA 海图属公有领域（Coast Survey FAQ，2026-12-07 核对），建议署名；服务自带「不适用于航行、不满足载图要求」声明，本 App 同样仅作辅助参考。ArcGIS 动态导出（非预切片），不做离线包。"),
        CatalogEntry(
            spec: TileSourceSpec(id: "maptiler-sat", name: "MapTiler 卫星影像（需自备密钥）",
                                 urlTemplate: "https://api.maptiler.com/tiles/satellite-v2/{z}/{x}/{y}.jpg?key={key}",
                                 maxZoom: 19, attribution: "© MapTiler © OpenStreetMap contributors"),
            group: .userKey, termsVerified: false, offlineAllowed: false, coverage: "全球",
            note: "须自备 MapTiler 密钥（免费档有额度）；URL 形式未实测、条款未核对【待核实】；署名常显；不做离线包。"),
        CatalogEntry(
            spec: TileSourceSpec(id: "tianditu-img", name: "天地图影像（需自备 tk）",
                                 urlTemplate: "https://t{s}.tianditu.gov.cn/img_w/wmts?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=img&STYLE=default&TILEMATRIXSET=w&FORMAT=tiles&TILECOL={x}&TILEROW={y}&TILEMATRIX={z}&tk={key}",
                                 maxZoom: 18, attribution: "天地图"),
            group: .userKey, termsVerified: false, offlineAllowed: false, coverage: "全球（国内最佳）",
            note: "须自备 tk；子域 0–7；URL 形式来自公开接口说明、未实测；tk 类型与 Referer 校验、离线与缓存条款【待核实】。"),
        CatalogEntry(
            spec: TileSourceSpec(id: "tianditu-cia", name: "天地图影像注记（需自备 tk）",
                                 urlTemplate: "https://t{s}.tianditu.gov.cn/cia_w/wmts?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=cia&STYLE=default&TILEMATRIXSET=w&FORMAT=tiles&TILECOL={x}&TILEROW={y}&TILEMATRIX={z}&tk={key}",
                                 maxZoom: 18, attribution: "天地图"),
            group: .userKey, termsVerified: false, offlineAllowed: false, coverage: "全球（国内最佳）",
            note: "与影像叠加使用；同上【待核实】。"),
    ]

    /// 天地图子域 t0–t7。
    public static func subdomains(for id: String) -> [String]? {
        id.hasPrefix("tianditu") ? (0...7).map(String.init) : nil
    }
}
