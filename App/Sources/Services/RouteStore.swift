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
    private(set) var revision = 0
    private(set) var readOnly = false
    var note: String?
    var activeID: String? { didSet { UserDefaults.standard.set(activeID, forKey: "routeActive"); leg = 0; alarm = XTEAlarm(); alarm.limitMeters = xteLimitNm * 1852; arrivalFired = false; targetETA = nil; revision += 1 } }
    private(set) var leg = 0
    private(set) var progress: RouteProgress?
    private(set) var xteExceeded = false
    var xteLimitNm: Double { didSet { UserDefaults.standard.set(xteLimitNm, forKey: "xteLimitNm"); alarm.limitMeters = xteLimitNm * 1852 } }
    @ObservationIgnored private var alarm = XTEAlarm()
    /// 到达圈半径（nm）：进入即切下一段；终点处触发到达告警。
    var arrivalNm: Double { didSet { UserDefaults.standard.set(arrivalNm, forKey: "arrivalNm") } }
    var arrivalAlarmOn: Bool { didSet { UserDefaults.standard.set(arrivalAlarmOn, forKey: "arrivalAlarm") } }
    /// 计划航速（kn）：SOG < 1 kn 时用于估算 ETA / 沿线天气。
    var plannedKnots: Double { didSet { UserDefaults.standard.set(plannedKnots, forKey: "plannedKn") } }
    /// 目标到达时刻（不持久化）：据此算出所需航速。
    var targetETA: Date?
    @ObservationIgnored private var arrivalFired = false

    /// 到目标时刻所需的平均航速（kn）；无目标、无进度或已过时刻返回 nil。
    var requiredKnots: Double? {
        guard let t = targetETA, let p = progress, !p.arrived else { return nil }
        let s = t.timeIntervalSinceNow
        return s > 60 ? p.remainingMeters / s / Units.mpsPerKnot : nil
    }

    var active: Route? { activeID.flatMap { id in routes.first { $0.id == id } } }
    private var url: URL { URL.applicationSupportDirectory.appending(path: "routes.json") }

    init() {
        xteLimitNm = UserDefaults.standard.object(forKey: "xteLimitNm") as? Double ?? 0.05
        arrivalNm = UserDefaults.standard.object(forKey: "arrivalNm") as? Double ?? 0.05
        arrivalAlarmOn = UserDefaults.standard.object(forKey: "arrivalAlarm") as? Bool ?? true
        plannedKnots = UserDefaults.standard.object(forKey: "plannedKn") as? Double ?? 10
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

    @discardableResult
    private func save() -> Bool {
        guard !readOnly else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let d = try JSONEncoder().encode(FileModel(schemaVersion: Self.currentSchema, routes: routes))
            try d.write(to: url, options: .atomic)
            return true
        } catch {
            // 保存失败必须让用户知道（此前被 try? 吞掉，界面仍提示「已导入」，审核 N-10）
            note = "航线保存失败：\(error.localizedDescription)。本次改动重启后会丢失"
            return false
        }
    }

    /// 导入 GPX / RTZ（security-scoped URL 先读入内存再解析，不改动原文件）。
    func importFile(_ u: URL) {
        guard !readOnly else { note = "航线库只读，无法导入"; return }
        let scoped = u.startAccessingSecurityScopedResource(); defer { if scoped { u.stopAccessingSecurityScopedResource() } }
        do {
            var data = try Data(contentsOf: u)
            var name = u.lastPathComponent
            if data.starts(with: [0x50, 0x4B]) {      // ZIP 封装（部分 RTZ 导出为 ZIP）：用自写读取器取出第一个 .rtz/.xml/.gpx
                // 航线文件本身 ≤ 5 MB：ZIP 目录阶段就按声明大小拒绝，不先完整解压再判断（审核 C-07）
                var limits = ZipReader.Limits()
                limits.maxEntries = 64; limits.maxEntrySize = RouteImporter.maxBytes; limits.maxTotalSize = 4 * RouteImporter.maxBytes
                let z = try ZipReader(data: data, limits: limits)
                guard let e = z.entries.first(where: { ["rtz", "xml", "gpx"].contains(($0.name as NSString).pathExtension.lowercased()) && !$0.isDirectory }) else { throw RouteImportError.noWaypoints }
                data = try z.read(e); name = (e.name as NSString).lastPathComponent
            }
            let rs = try RouteImporter.parse(data, fileName: name)
            routes += rs; revision += 1; if save() { note = "已导入 \(rs.count) 条航线" }
        } catch RouteImportError.zipNotSupported { note = "ZIP 内仍是 ZIP，已拒绝"
        } catch ZipError.tooLarge { note = "ZIP 内文件超过 5 MB，已拒绝"
        } catch is ZipError { note = "ZIP 不安全或已损坏，已拒绝"
        } catch RouteImportError.tooLarge { note = "文件超过 5 MB，已拒绝"
        } catch RouteImportError.tooManyWaypoints { note = "航路点超过 5000 个，已拒绝"
        } catch RouteImportError.invalidCoordinate { note = "文件含越界坐标，已拒绝"
        } catch RouteImportError.noWaypoints { note = "未找到航路点（至少需要 2 个）"
        } catch { note = "不是有效的 GPX / RTZ 文件" }
    }

    /// 复制当前激活航线为反向航线并激活。
    func reverseActive() {
        guard !readOnly, let r = active else { return }
        let v = r.reversed(); routes.append(v); save(); activeID = v.id
    }

    /// 取消激活（不删除航线）。
    func clearActive() { activeID = nil; progress = nil; xteExceeded = false }

    /// 手动指定下一航路点（`index` 为目的点序号，≥1）。
    func setNext(_ index: Int) {
        guard let r = active, index >= 1, index < r.points.count else { return }
        leg = index - 1; arrivalFired = false
    }

    func remove(_ id: String) { guard !readOnly else { return }; if activeID == id { activeID = nil; progress = nil }; routes.removeAll { $0.id == id }; revision += 1; save() }

    /// 2 Hz 调用：前进航段、刷新导航量；返回 true 表示应响一次 XTE 告警。
    func tick(_ snap: OwnShipSnapshot, at t: Double, shipLengthMeters: Double = 150) -> Bool {
        guard let r = active, let p = snap.position, p.fresh else { progress = nil; xteExceeded = false; return false }
        let rad = arrivalNm * 1852
        leg = RouteNav.advancedLeg(r, leg: leg, lat: p.value.latitude, lon: p.value.longitude, arrival: rad)
        let sog = (snap.velocity?.fresh == true) ? snap.velocity?.value.sogKnots : nil
        progress = RouteNav.evaluate(r, leg: leg, lat: p.value.latitude, lon: p.value.longitude, sogKnots: sog, arrival: rad, shipLengthMeters: shipLengthMeters)
        guard let pr = progress else { return false }
        if pr.arrived { if !arrivalFired { arrivalFired = true; if arrivalAlarmOn { return true } } } else { arrivalFired = false }
        xteExceeded = abs(pr.xteMeters) > alarm.limitMeters
        return alarm.check(xteMeters: pr.xteMeters, sogKnots: sog, at: t)
    }
}
