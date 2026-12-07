import Foundation
import Observation
import NaviCore

/// 航线库：routes.json（带 schemaVersion；读到更高版本只读），激活航线与当前航段，XTE 告警状态。
@MainActor
@Observable
final class RouteStore {
    static let currentSchema = 1
    private struct FileModel: Codable { var schemaVersion: Int; var routes: [Route] }

    private(set) var routes: [Route] = []
    private(set) var readOnly = false
    var note: String?
    var activeID: String? { didSet { UserDefaults.standard.set(activeID, forKey: "routeActive"); leg = 0; alarm = XTEAlarm() } }
    private(set) var leg = 0
    private(set) var progress: RouteProgress?
    private(set) var xteExceeded = false
    var xteLimitNm: Double { didSet { UserDefaults.standard.set(xteLimitNm, forKey: "xteLimitNm"); alarm.limitMeters = xteLimitNm * 1852 } }
    @ObservationIgnored private var alarm = XTEAlarm()

    var active: Route? { activeID.flatMap { id in routes.first { $0.id == id } } }
    private var url: URL { URL.applicationSupportDirectory.appending(path: "routes.json") }

    init() {
        xteLimitNm = UserDefaults.standard.object(forKey: "xteLimitNm") as? Double ?? 0.05
        alarm.limitMeters = xteLimitNm * 1852
        if let d = try? Data(contentsOf: url) {
            do {
                let f = try JSONDecoder().decode(FileModel.self, from: d)
                routes = f.routes
                if f.schemaVersion > Self.currentSchema { readOnly = true; note = "航线库来自更新版本，只读" }
            } catch { readOnly = true; note = "航线库无法读取，已保护为只读（原文件未改动）" }
        }
        let id = UserDefaults.standard.string(forKey: "routeActive")
        if let id, routes.contains(where: { $0.id == id }) { activeID = id }
    }

    private func save() {
        guard !readOnly else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(FileModel(schemaVersion: Self.currentSchema, routes: routes)) { try? d.write(to: url, options: .atomic) }
    }

    /// 导入 GPX / RTZ（security-scoped URL 先读入内存再解析，不改动原文件）。
    func importFile(_ u: URL) {
        guard !readOnly else { note = "航线库只读，无法导入"; return }
        let scoped = u.startAccessingSecurityScopedResource(); defer { if scoped { u.stopAccessingSecurityScopedResource() } }
        do {
            var data = try Data(contentsOf: u)
            var name = u.lastPathComponent
            if data.starts(with: [0x50, 0x4B]) {      // ZIP 封装（部分 RTZ 导出为 ZIP）：用自写读取器取出第一个 .rtz/.xml/.gpx
                let z = try ZipReader(data: data)
                guard let e = z.entries.first(where: { ["rtz", "xml", "gpx"].contains(($0.name as NSString).pathExtension.lowercased()) && !$0.isDirectory }) else { throw RouteImportError.noWaypoints }
                data = try z.read(e); name = (e.name as NSString).lastPathComponent
            }
            let rs = try RouteImporter.parse(data, fileName: name)
            routes += rs; save(); note = "已导入 \(rs.count) 条航线"
        } catch RouteImportError.zipNotSupported { note = "ZIP 内仍是 ZIP，已拒绝"
        } catch is ZipError { note = "ZIP 不安全或已损坏，已拒绝"
        } catch RouteImportError.tooLarge { note = "文件超过 5 MB，已拒绝"
        } catch RouteImportError.tooManyWaypoints { note = "航路点超过 5000 个，已拒绝"
        } catch RouteImportError.invalidCoordinate { note = "文件含越界坐标，已拒绝"
        } catch RouteImportError.noWaypoints { note = "未找到航路点（至少需要 2 个）"
        } catch { note = "不是有效的 GPX / RTZ 文件" }
    }

    func remove(_ id: String) { guard !readOnly else { return }; if activeID == id { activeID = nil; progress = nil }; routes.removeAll { $0.id == id }; save() }

    /// 2 Hz 调用：前进航段、刷新导航量；返回 true 表示应响一次 XTE 告警。
    func tick(_ snap: OwnShipSnapshot, at t: Double) -> Bool {
        guard let r = active, let p = snap.position, p.fresh else { progress = nil; xteExceeded = false; return false }
        leg = RouteNav.advancedLeg(r, leg: leg, lat: p.value.latitude, lon: p.value.longitude)
        let sog = (snap.velocity?.fresh == true) ? snap.velocity?.value.sogKnots : nil
        progress = RouteNav.evaluate(r, leg: leg, lat: p.value.latitude, lon: p.value.longitude, sogKnots: sog)
        guard let pr = progress else { return false }
        xteExceeded = abs(pr.xteMeters) > alarm.limitMeters
        return alarm.check(xteMeters: pr.xteMeters, sogKnots: sog, at: t)
    }
}
