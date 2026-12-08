import Foundation
import Observation
import NaviCore

/// 泊位库：泊位线本地存储（Application Support/berths.json，带 schemaVersion），可导出 GPX。
/// 读到更高版本的文件时只读，避免旧版本覆盖新数据（SPEC：数据文件带 schemaVersion）。
@MainActor
@Observable
final class BerthStore {
    static let currentSchema = 1
    private struct FileModel: Codable { var schemaVersion: Int; var lines: [BerthLine] }

    private(set) var lines: [BerthLine] = []
    private(set) var revision = 0
    var activeID: String? { didSet { UserDefaults.standard.set(activeID, forKey: "berthActive"); revision += 1 } }
    private(set) var readOnly = false
    var note: String?

    // 在地图上画线时的草稿
    var drawing = false { didSet { revision += 1 } }
    var draft: [GeoPoint] = [] { didSet { revision += 1 } }
    var drawKind: BerthLineKind = .side

    private var url: URL { URL.applicationSupportDirectory.appending(path: "berths.json") }

    init() {
        activeID = UserDefaults.standard.string(forKey: "berthActive")
        guard let d = try? Data(contentsOf: url) else { return }
        do {
            let f = try JSONDecoder().decode(FileModel.self, from: d)
            lines = f.lines
            if f.schemaVersion > Self.currentSchema { readOnly = true; note = "泊位库来自更新版本，只读" }
        } catch {
            readOnly = true; note = "泊位库无法读取，已保护为只读（原文件未改动）"
        }
    }

    private func save() {
        guard !readOnly else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(FileModel(schemaVersion: Self.currentSchema, lines: lines)) { try? d.write(to: url, options: .atomic) }
    }

    func add(_ l: BerthLine) { guard !readOnly else { return }; lines.append(l); if activeID == nil && l.kind == .side { activeID = l.id }; revision += 1; save() }
    func remove(_ id: String) { guard !readOnly else { return }; lines.removeAll { $0.id == id }; if activeID == id { activeID = nil }; revision += 1; save() }
    func flip(_ id: String) { guard !readOnly, let i = lines.firstIndex(where: { $0.id == id }) else { return }; lines[i].flipWaterSide(); revision += 1; save() }
    func rename(_ id: String, _ name: String) { guard !readOnly, let i = lines.firstIndex(where: { $0.id == id }) else { return }; lines[i].name = name; revision += 1; save() }
    func updatePoints(_ id: String, _ points: [GeoPoint]) {
        guard !readOnly, points.count >= 2, let i = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[i].points = points; revision += 1; save()
    }

    /// 导入 GPX 泊位线文件（支持 `BerthStore.gpx()` 与标准 GPX `<trk>`/`<rte>`）。
    func importGPX(_ url: URL, waterPoint: GeoPoint?) {
        guard !readOnly else { note = "泊位库只读，无法导入"; return }
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let imported = try BerthLine.fromGPX(data, waterPoint: waterPoint)
            guard !imported.isEmpty else { note = "GPX 中未找到有效泊位线"; return }
            lines.append(contentsOf: imported)
            if activeID == nil, let firstSide = imported.first(where: { $0.kind == .side }) { activeID = firstSide.id }
            revision += 1; save()
            note = "已导入 \(imported.count) 条泊位线"
        } catch {
            note = "泊位 GPX 导入失败：\(error.localizedDescription)"
        }
    }

    /// STS 并靠他船 MMSI（nil = 关闭 STS 动态泊位）。
    var stsTargetMMSI: Int? { didSet { revision += 1 } }

    /// 当前用于计算的 SIDE 线：用户指定优先，否则按 250 m / 30° 自动优选（对标 SEAiq）。
    func active(near lat: Double?, lon: Double?, headingDeg: Double? = nil) -> BerthLine? {
        if let id = activeID, let l = lines.first(where: { $0.id == id && $0.kind == .side }) { return l }
        let sides = lines.filter { $0.kind == .side }
        if let lat, let lon { return Berthing.preferredLine(sides, lat: lat, lon: lon, headingDeg: headingDeg) }
        return sides.first
    }

    /// 离本船最近的 END 线（艏前 / 艉后限制线）；没有则 nil。
    func endLine(near lat: Double, lon: Double) -> BerthLine? {
        Berthing.nearestLine(lines.filter { $0.kind == .end }, lat: lat, lon: lon)
    }

    /// 距本船 ≤ 100 m 的船闸/航道中心线（Centerline）；超出 100 m 返回 nil。
    func centerline(near lat: Double, lon: Double) -> BerthLine? {
        let centers = lines.filter { $0.kind == .centerline }
        guard let best = Berthing.nearestLine(centers, lat: lat, lon: lon),
              let sd = best.signedDistance(from: Vec2(0, 0), in: LocalFrame(lat0: lat, lon0: lon)),
              abs(sd.d) <= 100 else { return nil }
        return best
    }

    // MARK: 草稿

    func startDrawing() { draft = []; drawing = true }
    func cancelDrawing() { draft = []; drawing = false }
    func finishDrawing(kind: BerthLineKind, waterPoint: GeoPoint) {
        defer { cancelDrawing() }
        guard let l = BerthLine.make(name: "泊位线 \(lines.count + 1)", kind: kind, points: draft, waterPoint: waterPoint) else {
            note = "至少需要两个点"; return
        }
        add(l)
    }

    // MARK: GPX 导出

    func gpx() -> String {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"NaviCopilot\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n"
        for l in lines {
            s += "<trk><name>\(Self.esc(l.name))</name><desc>\(l.kind.rawValue); waterSide=\(l.waterSide)</desc><trkseg>\n"
            for p in l.points { s += String(format: "<trkpt lat=\"%.8f\" lon=\"%.8f\"/>\n", p.lat, p.lon) }
            s += "</trkseg></trk>\n"
        }
        return s + "</gpx>\n"
    }
    private static func esc(_ t: String) -> String {
        t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
