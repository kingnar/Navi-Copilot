import Foundation
import Observation
import NaviCore

/// 本船轨迹：每 5 s 记一点，按保留时长裁剪（0 = 关闭），落盘到 Application Support（每分钟一次）。
@MainActor
@Observable
final class TrackLog {
    struct Pt: Codable, Equatable { var t: Double; var lat: Double; var lon: Double }
    private(set) var points: [Pt] = []
    private(set) var revision = 0
    /// 保留小时数：0 关闭。
    var hours: Int { didSet { UserDefaults.standard.set(hours, forKey: "trackHours"); trim(); revision += 1; if hours == 0 { points = []; save() } } }
    @ObservationIgnored private var lastSave = Date.distantPast
    private var url: URL { URL.applicationSupportDirectory.appending(path: "track.json") }

    init() {
        hours = UserDefaults.standard.object(forKey: "trackHours") as? Int ?? 6
        if let d = try? Data(contentsOf: url), let p = try? JSONDecoder().decode([Pt].self, from: d) { points = p; trim() }
    }

    /// 每 0.5 s 调用；位置新鲜才记点。
    func tick(_ snap: OwnShipSnapshot) {
        guard hours > 0, let p = snap.position, p.fresh else { return }
        let now = Date().timeIntervalSince1970
        if let l = points.last, now - l.t < 5 { return }
        points.append(Pt(t: now, lat: p.value.latitude, lon: p.value.longitude))
        trim(); revision += 1
        if Date().timeIntervalSince(lastSave) > 60 { save() }
    }

    func clear() { points = []; revision += 1; save() }

    private func trim() {
        let cut = Date().timeIntervalSince1970 - Double(hours) * 3600
        if let i = points.firstIndex(where: { $0.t >= cut }), i > 0 { points.removeFirst(i) }
        else if points.last.map({ $0.t < cut }) == true { points = [] }
    }

    private func save() {
        lastSave = Date()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(points) { try? d.write(to: url, options: .atomic) }
    }
}
