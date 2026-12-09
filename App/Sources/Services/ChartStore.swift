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
    /// M_COVR 数据覆盖范围；nil（图幅没有 M_COVR 或旧缓存）时退回外包框。
    var coverage: S57Coverage?
    var featureCount: Int
    var contours: [Double]      // 图内存在的 VALDCO（升序）
    var updateFiles: [String]   // 导入包里发现的 .001+ 更新文件名（含已应用与未应用）
    /// 未能应用的更新文件名（失败的那份与其后被跳过的、以及旧版导入时没保存内容的）。nil = 旧索引，退回以 `updateFiles` 为准。
    var unappliedUpdates: [String]?
    /// 更新应用情况的人话说明（失败原因等）。
    var updateNote: String?
    var incompleteRings: Int
    var enabled: Bool
    var cacheVersion: Int
    var note: String?
    /// 重建时进程中断过的图幅：已停用且不再自动重建，防崩溃循环（审核 N-07）。可选字段以兼容旧索引。
    var quarantined: Bool?

    /// 该点是否在图幅数据覆盖内：先看外包框，再看 M_COVR（有则以它为准，避免把框内的无数据区当成有图）。
    func covers(lat: Double, lon: Double) -> Bool {
        guard bbox.count == 4, lon >= bbox[0], lon <= bbox[2], lat >= bbox[1], lat <= bbox[3] else { return false }
        return coverage?.contains(lon: lon, lat: lat) ?? true
    }
    var hasUnappliedUpdates: Bool { unappliedCount > 0 }
    var unappliedCount: Int { unappliedUpdates?.count ?? updateFiles.count }
}

enum ChartImportError: Error { case noCells, badZip, parse(String), tooLarge }

@MainActor
@Observable
final class ChartStore {
    static let schema = 1
    static let cacheVersion = 38
    private struct FileModel: Codable { var schemaVersion: Int; var charts: [ChartInfo] }

    private(set) var charts: [ChartInfo] = []
    var note: String?
    var busy = false
    private(set) var readOnly = false
    /// 变化计数：MapController 据此重装图层。
    private(set) var revision = 0
    /// 安全水深（米）。只改样式阈值，不重建缓存。同时作为 S-52 的安全等深线值（NOAA ENC Online 对照时二者取同值）。
    var safetyDepth: Double { didSet { UserDefaults.standard.set(safetyDepth, forKey: "safetyDepthM"); revision += 1 } }
    /// 浅水 / 深水等深线（米，S-52 默认 2 / 30）与「四色水深」开关（默认两色）。只改样式，不重建缓存。
    var shallowContour: Double { didSet { UserDefaults.standard.set(shallowContour, forKey: "shallowContourM"); revision += 1 } }
    var deepContour: Double { didSet { UserDefaults.standard.set(deepContour, forKey: "deepContourM"); revision += 1 } }
    /// S-52 显示类别：0 = 仅基本（Displaybase），1 = 标准，2 = 全部（含 Other，默认：NOAA ENC Online 即全显示）。只改样式，不重建缓存。
    var displayCategory: Int { didSet { UserDefaults.standard.set(displayCategory, forKey: "s52DisplayCategory"); revision += 1 } }
    /// 文字组：false 时只显示重要文字（文字组号 < 20；OpenCPN `s52plib.cpp` 的 ImportantTextOnly 规则：组号 ≥ 20 即隐藏）。只改样式，不重建缓存。
    var showAllText: Bool { didSet { UserDefaults.standard.set(showAllText, forKey: "s52ShowAllText"); revision += 1 } }
    /// 航海员显示选项（B6）。全部只改样式，不重建缓存（缓存里同时存了两套属性）。
    var simplifiedSymbols: Bool { didSet { UserDefaults.standard.set(simplifiedSymbols, forKey: "s52SimplifiedSymbols"); revision += 1 } }
    var plainBoundaries: Bool { didSet { UserDefaults.standard.set(plainBoundaries, forKey: "s52PlainBoundaries"); revision += 1 } }
    var shallowPattern: Bool { didSet { UserDefaults.standard.set(shallowPattern, forKey: "s52ShallowPattern"); revision += 1 } }
    var contourLabels: Bool { didSet { UserDefaults.standard.set(contourLabels, forKey: "s52ContourLabels"); revision += 1 } }
    var showQuality: Bool { didSet { UserDefaults.standard.set(showQuality, forKey: "s52ShowQuality"); revision += 1 } }
    /// 符号 / 线宽尺寸档（B5）：紧凑 / 适中 / S-52 实物尺寸。
    var sizePreset: Int { didSet { UserDefaults.standard.set(sizePreset, forKey: "s52SizePreset"); S52Symbols.sizePreset = S52Symbols.SizePreset(rawValue: sizePreset) ?? .compact; revision += 1 } }
    var fourShades: Bool { didSet { UserDefaults.standard.set(fourShades, forKey: "fourShades"); revision += 1 } }

    nonisolated static var dir: URL { URL.applicationSupportDirectory.appending(path: "Charts", directoryHint: .isDirectory) }
    private var indexURL: URL { Self.dir.appending(path: "index.json") }
    func geojsonURL(_ id: String) -> URL { Self.dir.appending(path: "\(id).geojson") }
    private func rawURL(_ id: String) -> URL { Self.dir.appending(path: "\(id).000") }

    init() {
        let d = UserDefaults.standard.double(forKey: "safetyDepthM")
        safetyDepth = d > 0 ? d : 10
        let sh = UserDefaults.standard.double(forKey: "shallowContourM"), dp = UserDefaults.standard.double(forKey: "deepContourM")
        shallowContour = sh > 0 ? sh : 2
        deepContour = dp > 0 ? dp : 30
        fourShades = UserDefaults.standard.bool(forKey: "fourShades")
        let ud = UserDefaults.standard
        simplifiedSymbols = ud.bool(forKey: "s52SimplifiedSymbols")
        plainBoundaries = ud.bool(forKey: "s52PlainBoundaries")
        shallowPattern = ud.bool(forKey: "s52ShallowPattern")
        contourLabels = ud.object(forKey: "s52ContourLabels") == nil ? true : ud.bool(forKey: "s52ContourLabels")
        showQuality = ud.bool(forKey: "s52ShowQuality")
        sizePreset = ud.object(forKey: "s52SizePreset") == nil ? 0 : ud.integer(forKey: "s52SizePreset")
        showAllText = UserDefaults.standard.object(forKey: "s52ShowAllText") == nil ? true : UserDefaults.standard.bool(forKey: "s52ShowAllText")
        displayCategory = UserDefaults.standard.object(forKey: "s52DisplayCategory") == nil ? 2 : UserDefaults.standard.integer(forKey: "s52DisplayCategory")   // 启动参数是字符串，object as? Int 取不到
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
        for u in [geojsonURL(id), rawURL(id)] + Self.storedUpdateURLs(id) { try? FileManager.default.removeItem(at: u) }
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
                guard cs.allSatisfy({ ($0.data?.count ?? 0) <= Self.maxCellBytes }) else { throw ChartImportError.tooLarge }
                return cs
            }.value
            var added = 0, updatedOnly = 0, refused: [String] = []
            for c in cells {
                // 只含更新文件的包：并入已有图幅保存的基础图幅与更新，再整体重建
                var base = c.data, updates = c.updates
                let existing = charts.first(where: { $0.id == c.name })
                if base == nil {
                    guard let existing else { refused.append("\(c.name)（只有更新文件，没有对应的基础图幅，请先导入 .000）"); continue }
                    let stored = await Self.loadStored(existing.id)
                    guard let b = stored.base else { refused.append("\(c.name)（本地基础图幅已丢失，请重新导入 .000）"); continue }
                    base = b
                    updates = Self.mergeUpdates(stored.updates, c.updates)
                }
                // 先建到临时目录，核对版次后再替换正式缓存，避免旧版图覆盖新版图（审核 N-08）
                let tmp = Self.dir.appending(path: ".import-\(UUID().uuidString)", directoryHint: .isDirectory)
                defer { try? FileManager.default.removeItem(at: tmp) }
                let info = try await Self.build(name: c.name, data: base!, updates: updates, dir: tmp)
                if let old = charts.first(where: { $0.id == info.id }) {
                    if Self.isDowngrade(new: info, old: old) {
                        refused.append("\(info.id)（已有 ED\(old.edition) UPD\(old.update)，导入的是 ED\(info.edition) UPD\(info.update)）"); continue
                    }
                    // 更新包没带来任何新的已应用更新（重复导入、跳号、版次不符等）：保持原图幅不变并说明原因
                    if c.data == nil, info.edition == old.edition, info.update == old.update {
                        refused.append("\(info.id)（更新未能应用：\(info.updateNote ?? "没有比当前 UPD\(old.update) 更新的文件")）"); continue
                    }
                }
                try Self.commit(info, from: tmp)
                charts.removeAll { $0.id == info.id }
                charts.append(info)
                if c.data == nil { updatedOnly += 1 } else { added += 1 }
            }
            save()
            var msg = "已导入 \(added) 个图幅"
            if updatedOnly > 0 { msg += "，更新 \(updatedOnly) 个图幅" }
            let partial = charts.filter { $0.hasUnappliedUpdates }.map(\.id)
            if !partial.isEmpty { msg += "；以下图幅有未应用的更新文件（已禁止用于净空计算）：" + partial.joined(separator: "、") }
            if !refused.isEmpty { msg += "；已拒绝：" + refused.joined(separator: "、") }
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
        let stored = await Self.loadStored(id)
        guard let data = stored.base else { return }
        let old = charts[i]
        // 旧版导入只记了更新文件名、没存内容：这些文件无法应用，继续标记为未应用
        let have = Set(stored.updates.map { $0.name.uppercased() })
        let missing = old.updateFiles.filter { !have.contains(($0 as NSString).lastPathComponent.uppercased()) }
        // 重建前写 marker：若解析中进程崩溃，下次启动据此隔离该图幅而不是反复崩溃
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        try? old.id.write(to: rebuildMarker, atomically: true, encoding: .utf8)
        let tmp = Self.dir.appending(path: ".rebuild-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            let n = try await Self.build(name: old.id, data: data, updates: stored.updates, missingUpdates: missing, dir: tmp, enabled: old.enabled)
            try Self.commit(n, from: tmp)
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

    struct UpdateFile { var name: String; var data: Data }
    /// `data == nil` 表示这个包里只有更新文件（没有 .000）。
    struct Cell { var name: String; var data: Data?; var updates: [UpdateFile] }

    /// 更新文件扩展名：三位数字且 > 0（`.001`…`.999`）。
    nonisolated static func updateSerial(_ fileName: String) -> Int? {
        let e = (fileName as NSString).pathExtension
        guard e.count == 3, let n = Int(e), n > 0 else { return nil }
        return n
    }
    nonisolated static func sortedUpdates(_ u: [UpdateFile]) -> [UpdateFile] {
        u.sorted { (updateSerial($0.name) ?? 0, $0.name) < (updateSerial($1.name) ?? 0, $1.name) }
    }
    /// 已保存的更新与新导入的更新合并：同序号后者覆盖。
    nonisolated static func mergeUpdates(_ old: [UpdateFile], _ new: [UpdateFile]) -> [UpdateFile] {
        var m: [Int: UpdateFile] = [:]
        for u in old + new { if let n = updateSerial(u.name) { m[n] = u } }
        return sortedUpdates(Array(m.values))
    }
    nonisolated static func storedUpdateURLs(_ id: String) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasPrefix("\(id).") && updateSerial($0) != nil }.map { dir.appending(path: $0) }
    }
    /// 读取本地保存的基础图幅与全部更新文件（后台线程）。
    nonisolated static func loadStored(_ id: String) async -> (base: Data?, updates: [UpdateFile]) {
        await Task.detached(priority: .userInitiated) {
            let base = try? Data(contentsOf: dir.appending(path: "\(id).000"))
            let ups = storedUpdateURLs(id).compactMap { u in (try? Data(contentsOf: u)).map { UpdateFile(name: u.lastPathComponent, data: $0) } }
            return (base, sortedUpdates(ups))
        }.value
    }
    /// 把临时目录里的缓存文件原子替换进正式目录，并清掉不再属于该图幅的旧更新文件。
    nonisolated static func commit(_ info: ChartInfo, from tmp: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let names = (try fm.contentsOfDirectory(atPath: tmp.path)).filter { !$0.hasPrefix(".") }
        for f in names { try replaceAtomically(dir.appending(path: f), with: tmp.appending(path: f)) }
        for u in storedUpdateURLs(info.id) where !names.contains(u.lastPathComponent) { try? fm.removeItem(at: u) }
    }
    nonisolated static func describe(_ e: S57UpdateError) -> String {
        switch e {
        case .sequenceGap(let ex, let got): return "更新序号不连续（应为 .\(String(format: "%03d", ex))，实为 .\(String(format: "%03d", got))）"
        case .editionMismatch(let b, let u): return "更新的版次与基础图幅不符（基础 EDTN \(b)，更新 EDTN \(u)）"
        case .cellMismatch(let b, let u): return "更新不属于该图幅（\(u) vs \(b)）"
        case .versionMismatch(let m), .missingRecord(let m), .duplicateRecord(let m), .badPointerOperation(let m), .danglingReference(let m), .malformed(let m): return m
        }
    }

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
            func readUpdates(_ b: String) throws -> [UpdateFile] {
                var ups: [UpdateFile] = []
                for e in z.entries where !e.isDirectory && base(e.name) == b && updateSerial(e.name) != nil {
                    guard e.size <= maxCellBytes else { throw ChartImportError.tooLarge }
                    budget -= e.size
                    guard budget >= 0 else { throw ChartImportError.tooLarge }
                    ups.append(UpdateFile(name: (e.name as NSString).lastPathComponent, data: try z.read(e)))
                }
                return sortedUpdates(ups)
            }
            var seen: Set<String> = []
            for e in z.entries where !e.isDirectory && ext(e.name) == "000" {
                // 读之前按声明大小预过滤：单图幅 ≤ maxCellBytes，累计 ≤ maxExtractBytes，防 OOM
                guard e.size <= maxCellBytes else { throw ChartImportError.tooLarge }
                budget -= e.size
                guard budget >= 0 else { throw ChartImportError.tooLarge }
                let b = base(e.name)
                seen.insert(b)
                out.append(Cell(name: b, data: try z.read(e), updates: try readUpdates(b)))
            }
            // 只有更新文件、没有 .000 的图幅（例如单独下发的周更新包）
            for b in Set(z.entries.filter { !$0.isDirectory && updateSerial($0.name) != nil }.map { base($0.name) }).subtracting(seen).sorted() {
                out.append(Cell(name: b, data: nil, updates: try readUpdates(b)))
            }
            guard !out.isEmpty else { throw ChartImportError.noCells }
            return out
        }
        let n = ((fileName as NSString).deletingPathExtension).uppercased()
        if updateSerial(fileName) != nil { return [Cell(name: n, data: nil, updates: [UpdateFile(name: fileName, data: data)])] }
        return [Cell(name: n, data: data, updates: [])]
    }

    /// 解析并写缓存（后台线程）。
    nonisolated static func build(name: String, data: Data, updates: [UpdateFile], missingUpdates: [String] = [], dir: URL, enabled: Bool = true) async throws -> ChartInfo {
        try await Task.detached(priority: .userInitiated) {
            var cell = try S57Cell(data: data)
            let report = cell.applyAll(sortedUpdates(updates).map { ($0.name, $0.data) })
            let ds = try S57Dataset(cell: cell, catalogue: try Catalogue.bundled())
            let unapplied = report.unapplied + missingUpdates
            var updateNote: String?
            if let f = report.failed { updateNote = "\(f.name) 未应用：\(describe(f.error))" + (report.skipped.isEmpty ? "" : "；其后 \(report.skipped.count) 个更新文件已跳过") }
            else if !missingUpdates.isEmpty { updateNote = "\(missingUpdates.count) 个更新文件内容未保存，请重新导入含更新的数据包" }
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
            let depthAreas = ds.features.compactMap { S57Hazard.DepthArea(feature: $0) }
            let floatingAtons = Set(ds.features.compactMap { f -> String? in
                guard S57Topmark.floatingHosts.contains(f.acronym), case .point(let c)? = f.geometry else { return nil }
                return S57Topmark.key(c)
            })
            let json = S57GeoJSON.data(ds.features, depthEdges: ds.depthEdges, extra: { f in
                var x: [String: Any] = [:]
                if case .int(let sc)? = f.attrs["SCAMIN"], sc > 0 { x["zb"] = scaminBucket(sc, lat: lat0) } else { x["zb"] = 0 }
                if case .point? = f.geometry { for (k, v) in S52Symbols.properties(for: f, depthAreas: depthAreas, floatingAtons: floatingAtons) { x[k] = v } }
                else if case .soundings? = f.geometry { if let d = S52Symbols.handwrittenCategory(for: f) { x["dc"] = d } }
                else { for (k, v) in S52Symbols.shapeProperties(for: f, depthAreas: depthAreas) { x[k] = v } }
                return x
            })
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try json.write(to: dir.appending(path: "\(name).geojson"), options: .atomic)
            try data.write(to: dir.appending(path: "\(name).000"), options: .atomic)
            for u in updates { try u.data.write(to: dir.appending(path: "\(name).\((u.name as NSString).pathExtension)"), options: .atomic) }
            return ChartInfo(id: name, title: m.name.isEmpty ? name : m.name, edition: m.edition, update: m.update, issueDate: m.issueDate,
                             intendedUsage: m.intendedUsage, compilationScale: m.compilationScale, soundingDatum: m.soundingDatum,
                             verticalDatum: m.verticalDatum, bbox: [w, s, e, n], coverage: S57Coverage(features: ds.features), featureCount: ds.features.count, contours: contours,
                             updateFiles: sortedUpdates(updates).map(\.name) + missingUpdates, unappliedUpdates: unapplied, updateNote: updateNote, incompleteRings: ds.incompleteRings, enabled: enabled, cacheVersion: cacheVersion,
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
