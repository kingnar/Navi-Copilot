import Foundation
import Observation
import NaviCore
import S57Kit

/// 已导入的 S-57 图幅（元数据 + 缓存路径）。原始 .000 与 GeoJSON 缓存都放 Application Support/Charts（Caches 会被系统清）。
struct ChartInfo: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var edition: String
    var update: String
    var issueDate: String
    var intendedUsage: Int
    var compilationScale: Int
    var soundingDatum: Int
    var verticalDatum: Int
    var bbox: [Double]          // w, s, e, n
    var featureCount: Int
    var contours: [Double]      // 图内存在的 VALDCO（升序）
    var updateFiles: [String]   // 导入包里发现的 .001+ 更新文件名（v1 不应用）
    var incompleteRings: Int
    var enabled: Bool
    var cacheVersion: Int
    var note: String?

    var hasUnappliedUpdates: Bool { !updateFiles.isEmpty }
}

enum ChartImportError: Error { case noCells, badZip, parse(String) }

@MainActor
@Observable
final class ChartStore {
    static let schema = 1
    static let cacheVersion = 4
    private struct FileModel: Codable { var schemaVersion: Int; var charts: [ChartInfo] }

    private(set) var charts: [ChartInfo] = []
    var note: String?
    var busy = false
    private(set) var readOnly = false
    /// 变化计数：MapController 据此重装图层。
    private(set) var revision = 0
    /// 安全水深（米）。只改样式阈值，不重建缓存。
    var safetyDepth: Double { didSet { UserDefaults.standard.set(safetyDepth, forKey: "safetyDepthM"); revision += 1 } }

    static var dir: URL { URL.applicationSupportDirectory.appending(path: "Charts", directoryHint: .isDirectory) }
    private var indexURL: URL { Self.dir.appending(path: "index.json") }
    func geojsonURL(_ id: String) -> URL { Self.dir.appending(path: "\(id).geojson") }
    private func rawURL(_ id: String) -> URL { Self.dir.appending(path: "\(id).000") }

    init() {
        let d = UserDefaults.standard.double(forKey: "safetyDepthM")
        safetyDepth = d > 0 ? d : 10
        if let data = try? Data(contentsOf: indexURL) {
            do {
                let f = try JSONDecoder().decode(FileModel.self, from: data)
                charts = f.charts
                if f.schemaVersion > Self.schema { readOnly = true; note = "海图库来自更新版本，只读" }
            } catch { readOnly = true; note = "海图库无法读取，已保护为只读（原文件未改动）" }
        }
        // 解析器升级后缓存过期：用保留的原始 .000 重建
        let stale = charts.filter { $0.cacheVersion != Self.cacheVersion }
        if !readOnly, !stale.isEmpty { Task { for c in stale { await rebuild(c.id) } } }
    }

    private func save() {
        guard !readOnly else { return }
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(FileModel(schemaVersion: Self.schema, charts: charts)) { try? d.write(to: indexURL, options: .atomic) }
        revision += 1
    }

    func setEnabled(_ id: String, _ on: Bool) {
        guard let i = charts.firstIndex(where: { $0.id == id }) else { return }
        charts[i].enabled = on; save()
    }

    func remove(_ id: String) {
        guard !readOnly else { return }
        charts.removeAll { $0.id == id }
        for u in [geojsonURL(id), rawURL(id)] { try? FileManager.default.removeItem(at: u) }
        save()
    }

    /// 启用图幅中「≥ 安全水深的最小 VALDCO」；没有则取最深的一条。
    var safetyContour: Double? {
        let all = Set(charts.filter(\.enabled).flatMap(\.contours)).sorted()
        return all.first { $0 >= safetyDepth } ?? all.last
    }

    // MARK: 导入

    func importFile(_ u: URL) async {
        guard !readOnly else { note = "海图库只读，无法导入"; return }
        let scoped = u.startAccessingSecurityScopedResource(); defer { if scoped { u.stopAccessingSecurityScopedResource() } }
        busy = true; defer { busy = false }
        do {
            let data = try Data(contentsOf: u)
            let cells = try Self.extractCells(data, fileName: u.lastPathComponent)
            var added = 0
            for c in cells {
                let info = try await Self.build(name: c.name, data: c.data, updates: c.updates, dir: Self.dir)
                charts.removeAll { $0.id == info.id }
                charts.append(info); added += 1
            }
            save()
            note = "已导入 \(added) 个图幅" + (charts.contains { $0.hasUnappliedUpdates } ? "；检测到 .001+ 更新文件，v1 不应用" : "")
        } catch ChartImportError.noCells { note = "没有找到 .000 基础图幅"
        } catch S57Error.unsupportedDatum(let m) { note = "图幅被拒绝：\(m)"
        } catch S57Error.unsupportedTopology(let t) { note = "图幅被拒绝：拓扑结构 DSTR=\(t)（需 2 = 链节点）"
        } catch S57Error.notBaseCell { note = "不是基础图幅（DSID 不是 ENC 数据集）"
        } catch is ZipError { note = "ZIP 不安全或已损坏，已拒绝"
        } catch { note = "不是有效的 S-57 文件：\(error.localizedDescription)" }
    }

    private func rebuild(_ id: String) async {
        guard let i = charts.firstIndex(where: { $0.id == id }), let data = try? Data(contentsOf: rawURL(id)) else { return }
        let old = charts[i]
        if let n = try? await Self.build(name: old.id, data: data, updates: old.updateFiles, dir: Self.dir, enabled: old.enabled), let j = charts.firstIndex(where: { $0.id == id }) {
            charts[j] = n; save()
        }
    }

    struct Cell { var name: String; var data: Data; var updates: [String] }

    nonisolated static func extractCells(_ data: Data, fileName: String) throws -> [Cell] {
        if data.starts(with: [0x50, 0x4B]) {
            let z = try ZipReader(data: data)
            func base(_ n: String) -> String { ((n as NSString).lastPathComponent as NSString).deletingPathExtension.uppercased() }
            func ext(_ n: String) -> String { (n as NSString).pathExtension }
            var out: [Cell] = []
            for e in z.entries where !e.isDirectory && ext(e.name) == "000" {
                let b = base(e.name)
                let ups = z.entries.filter { base($0.name) == b && ext($0.name).count == 3 && Int(ext($0.name)).map { $0 > 0 } == true }.map { ($0.name as NSString).lastPathComponent }
                out.append(Cell(name: b, data: try z.read(e), updates: ups))
            }
            guard !out.isEmpty else { throw ChartImportError.noCells }
            return out
        }
        let n = ((fileName as NSString).deletingPathExtension).uppercased()
        return [Cell(name: n, data: data, updates: [])]
    }

    /// 解析并写缓存（后台线程）。
    nonisolated static func build(name: String, data: Data, updates: [String], dir: URL, enabled: Bool = true) async throws -> ChartInfo {
        try await Task.detached(priority: .userInitiated) {
            let ds = try S57Dataset(data: data, catalogue: try Catalogue.bundled())
            let m = ds.metadata
            var w = 180.0, s = 90.0, e = -180.0, n = -90.0
            func grow(_ c: Coord) { w = min(w, c.lon); e = max(e, c.lon); s = min(s, c.lat); n = max(n, c.lat) }
            for f in ds.features {
                switch f.geometry {
                case .point(let c)?: grow(c)
                case .soundings(let p)?: p.forEach { grow($0.0) }
                case .lines(let ls)?: ls.forEach { $0.forEach(grow) }
                case .polygon(let rs)?: rs.first?.forEach(grow)
                case nil: break
                }
            }
            guard w <= e else { throw ChartImportError.parse("没有几何") }
            let lat0 = (s + n) / 2
            let contours = Set(ds.features.filter { $0.acronym == "DEPCNT" }.compactMap { f -> Double? in
                if case .double(let v)? = f.attrs["VALDCO"] { return v }; if case .int(let v)? = f.attrs["VALDCO"] { return Double(v) }; return nil
            }).sorted()
            let json = S57GeoJSON.data(ds.features, extra: { f in
                var x: [String: Any] = [:]
                if case .int(let sc)? = f.attrs["SCAMIN"], sc > 0 { x["zb"] = scaminBucket(sc, lat: lat0) } else { x["zb"] = 0 }
                return x
            })
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try json.write(to: dir.appending(path: "\(name).geojson"), options: .atomic)
            try data.write(to: dir.appending(path: "\(name).000"), options: .atomic)
            return ChartInfo(id: name, title: m.name.isEmpty ? name : m.name, edition: m.edition, update: m.update, issueDate: m.issueDate,
                             intendedUsage: m.intendedUsage, compilationScale: m.compilationScale, soundingDatum: m.soundingDatum,
                             verticalDatum: m.verticalDatum, bbox: [w, s, e, n], featureCount: ds.features.count, contours: contours,
                             updateFiles: updates, incompleteRings: ds.incompleteRings, enabled: enabled, cacheVersion: cacheVersion,
                             note: ds.incompleteRings > 0 ? "\(ds.incompleteRings) 个面环未闭合" : nil)
        }.value
    }

    /// SCAMIN → 分桶 minzoom（向下取整到 {10,12,14,16,18}，即只会比严格值更早显示，不会把该显示的信息藏掉）。
    nonisolated static func scaminBucket(_ scamin: Int, lat: Double) -> Int {
        // MapLibre 512 px 瓦片：米/点 ≈ 78271.5·cosφ/2^z；1 pt ≈ 1/163 in ≈ 0.000156 m
        let z = log2(78271.5 * cos(lat * .pi / 180) / (0.000156 * Double(scamin)))
        let b = [10, 12, 14, 16, 18].last { Double($0) <= z.rounded(.down) } ?? 0
        return b
    }

    /// 当前显示比例尺分母（近似）。
    nonisolated static func displayScale(zoom: Double, lat: Double) -> Double {
        78271.5 * cos(lat * .pi / 180) / pow(2, zoom) / 0.000156
    }
}
