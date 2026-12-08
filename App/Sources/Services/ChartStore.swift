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
    /// 重建时进程中断过的图幅：已停用且不再自动重建，防崩溃循环（审核 N-07）。可选字段以兼容旧索引。
    var quarantined: Bool?

    var hasUnappliedUpdates: Bool { !updateFiles.isEmpty }
}

enum ChartImportError: Error { case noCells, badZip, parse(String), tooLarge }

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
        // 清理异常中断遗留的临时目录
        if let leftovers = try? FileManager.default.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: nil) {
            for u in leftovers where u.lastPathComponent.hasPrefix(".import-") || u.lastPathComponent.hasPrefix(".rebuild-") {
                try? FileManager.default.removeItem(at: u)
            }
        }
        // 上次重建中途进程消失（崩溃 / 被杀）：仅当仍未升级到当前 cacheVersion 时隔离（避免已落盘后删 marker 前被杀误隔离，#15）
        if let id = (try? String(contentsOf: rebuildMarker, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            if let i = charts.firstIndex(where: { $0.id == id }), charts[i].cacheVersion != Self.cacheVersion {
                charts[i].quarantined = true; charts[i].enabled = false
                charts[i].note = "上次重建该图幅时程序中断，已停用；请删除后重新导入"
                note = "海图 \(id) 上次重建中断，已停用以避免反复崩溃"
                if !readOnly { save() }
            }
            try? FileManager.default.removeItem(at: rebuildMarker)
        }
        // 解析器升级后缓存过期：用保留的原始 .000 重建（串行，逐个写 marker）
        let stale = charts.filter { $0.cacheVersion != Self.cacheVersion && $0.quarantined != true }
        if !readOnly, !stale.isEmpty { Task { await serial { for c in stale { await self.rebuild(c.id) } } } }
    }

    private var rebuildMarker: URL { Self.dir.appending(path: ".rebuilding") }
    /// 导入、重建串行执行，避免互相覆盖 charts / 缓存文件（审核 N-07）。
    private var gate: Task<Void, Never>?
    private func serial(_ body: @escaping @MainActor () async -> Void) async {
        let prev = gate
        let t = Task { @MainActor in await prev?.value; await body() }
        gate = t
        await t.value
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
        // 删除的若正是隔离图幅，清理其 marker 残留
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

    /// 单个输入文件 / 单个图幅的体积上限（防内存被撑爆；真实 ENC 单幅通常 < 10 MB）。
    nonisolated static let maxInputBytes = 300 * 1_048_576
    nonisolated static let maxCellBytes = 64 * 1_048_576

    func importFile(_ u: URL) async {
        guard !readOnly else { note = "海图库只读，无法导入"; return }
        await serial { await self.doImport(u) }
    }

    private func doImport(_ u: URL) async {
        let scoped = u.startAccessingSecurityScopedResource(); defer { if scoped { u.stopAccessingSecurityScopedResource() } }
        busy = true; defer { busy = false }
        do {
            // 读盘、解压、CRC 都在后台线程（审核 N-11）
            let name = u.lastPathComponent
            let cells: [Cell] = try await Task.detached(priority: .userInitiated) {
                let size = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard size <= Self.maxInputBytes else { throw ChartImportError.tooLarge }
                let data = try Data(contentsOf: u)
                let cs = try Self.extractCells(data, fileName: name)
                guard cs.allSatisfy({ $0.data.count <= Self.maxCellBytes }) else { throw ChartImportError.tooLarge }
                return cs
            }.value
            var added = 0, refused: [String] = []
            for c in cells {
                // 先建到临时目录，核对版次后再替换正式缓存，避免旧版图覆盖新版图（审核 N-08）
                let tmp = Self.dir.appending(path: ".import-\(UUID().uuidString)", directoryHint: .isDirectory)
                defer { try? FileManager.default.removeItem(at: tmp) }
                let info = try await Self.build(name: c.name, data: c.data, updates: c.updates, dir: tmp)
                if let old = charts.first(where: { $0.id == info.id }), Self.isDowngrade(new: info, old: old) {
                    refused.append("\(info.id)（已有 ED\(old.edition) UPD\(old.update)，导入的是 ED\(info.edition) UPD\(info.update)）"); continue
                }
                try FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
                for ext in ["geojson", "000"] {
                    try Self.replaceAtomically(Self.dir.appending(path: "\(info.id).\(ext)"), with: tmp.appending(path: "\(info.id).\(ext)"))
                }
                charts.removeAll { $0.id == info.id }
                charts.append(info); added += 1
            }
            save()
            var msg = "已导入 \(added) 个图幅"
            if charts.contains(where: { $0.hasUnappliedUpdates }) { msg += "；检测到 .001+ 更新文件，v1 不应用" }
            if !refused.isEmpty { msg += "；已拒绝降级导入：" + refused.joined(separator: "、") }
            note = msg
        } catch ChartImportError.noCells { note = "没有找到 .000 基础图幅"
        } catch ChartImportError.tooLarge { note = "文件过大（单文件 > \(Self.maxInputBytes / 1_048_576) MB 或单图幅 > \(Self.maxCellBytes / 1_048_576) MB），已拒绝"
        } catch S57Error.unsupportedDatum(let m) { note = "图幅被拒绝：\(m)"
        } catch S57Error.unsupportedTopology(let t) { note = "图幅被拒绝：拓扑结构 DSTR=\(t)（需 2 = 链节点）"
        } catch S57Error.notBaseCell { note = "不是基础图幅（DSID 不是 ENC 数据集）"
        } catch is ZipError { note = "ZIP 不安全或已损坏，已拒绝"
        } catch { note = "不是有效的 S-57 文件：\(error.localizedDescription)" }
    }

    /// 新版次是否低于已有版次（EDTN 优先，其次 UPDN）。无法解析为整数时不拦截。
    nonisolated static func isDowngrade(new: ChartInfo, old: ChartInfo) -> Bool {
        guard let ne = Int(new.edition.trimmingCharacters(in: .whitespacesAndNewlines)),
              let oe = Int(old.edition.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        if ne != oe { return ne < oe }
        guard let nu = Int(new.update.trimmingCharacters(in: .whitespacesAndNewlines)),
              let ou = Int(old.update.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return nu < ou
    }

    private func rebuild(_ id: String) async {
        guard let i = charts.firstIndex(where: { $0.id == id }) else { return }
        let rawFile = rawURL(id)
        let data: Data? = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: rawFile) }.value
        guard let data else { return }
        let old = charts[i]
        // 重建前写 marker：若解析中进程崩溃，下次启动据此隔离该图幅而不是反复崩溃
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        try? old.id.write(to: rebuildMarker, atomically: true, encoding: .utf8)
        let tmp = Self.dir.appending(path: ".rebuild-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            let n = try await Self.build(name: old.id, data: data, updates: old.updateFiles, dir: tmp, enabled: old.enabled)
            for ext in ["geojson", "000"] {
                try Self.replaceAtomically(Self.dir.appending(path: "\(n.id).\(ext)"), with: tmp.appending(path: "\(n.id).\(ext)"))
            }
            if let j = charts.firstIndex(where: { $0.id == id }) { charts[j] = n; save() }
        } catch {
            // 非崩溃的解析失败也须标隔离，防止每次启动重复拉起后台重建（#15）
            if let j = charts.firstIndex(where: { $0.id == id }) {
                charts[j].quarantined = true; charts[j].enabled = false
                charts[j].note = "重建失败（已停用）：\(error.localizedDescription)"
                save()
            }
        }
        try? FileManager.default.removeItem(at: rebuildMarker)
    }

    /// 原子替换（审核 C-06）：目标已存在时用 `replaceItemAt`，失败则旧文件原样保留；此前「先删后移」在空间不足 / 进程被杀时会丢图幅。
    nonisolated static func replaceAtomically(_ dst: URL, with src: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dst.path) { _ = try fm.replaceItemAt(dst, withItemAt: src) }
        else { try fm.moveItem(at: src, to: dst) }
    }

    struct Cell { var name: String; var data: Data; var updates: [String] }

    /// ZIP 解压预算（审核 C-07）：目录解析阶段就按声明大小拒绝；基础图幅累计超预算同样拒绝。
    nonisolated static let maxZipEntries = 5_000
    nonisolated static let maxZipEntryBytes = 256 * 1_048_576
    nonisolated static let maxZipTotalBytes = 1_073_741_824
    nonisolated static let maxExtractBytes = 256 * 1_048_576

    nonisolated static func extractCells(_ data: Data, fileName: String) throws -> [Cell] {
        if data.starts(with: [0x50, 0x4B]) {
            var limits = ZipReader.Limits()
            limits.maxEntries = maxZipEntries; limits.maxEntrySize = maxZipEntryBytes; limits.maxTotalSize = maxZipTotalBytes
            let z = try ZipReader(data: data, limits: limits)
            func base(_ n: String) -> String { ((n as NSString).lastPathComponent as NSString).deletingPathExtension.uppercased() }
            func ext(_ n: String) -> String { (n as NSString).pathExtension }
            var out: [Cell] = []
            var budget = maxExtractBytes
            for e in z.entries where !e.isDirectory && ext(e.name) == "000" {
                // 读之前按声明大小预过滤：单图幅 ≤ maxCellBytes，累计 ≤ maxExtractBytes，防 OOM
                guard e.size <= maxCellBytes else { throw ChartImportError.tooLarge }
                budget -= e.size
                guard budget >= 0 else { throw ChartImportError.tooLarge }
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
                case .polygon(let rs)?: rs.forEach { $0.forEach(grow) }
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
