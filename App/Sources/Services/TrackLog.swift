import Foundation
import Observation
import NaviCore

/// 本船历史航迹：包装 `TrackRecorder`（自适应抽稀 15 m / 3 m+30 s、12,000 点上限、MMSI 换船自动分段），
/// 落盘到 Application Support/track.json（兼容旧版单段数组）。
@MainActor
@Observable
final class TrackLog {
    private struct LegacyPt: Codable { var t: Double; var lat: Double; var lon: Double }
    private(set) var recorder: TrackRecorder
    private(set) var revision = 0
    /// 保留小时数：0 关闭。
    var hours: Int {
        didSet {
            UserDefaults.standard.set(hours, forKey: "trackHours")
            recorder.hours = hours
            recorder.trim(now: Date().timeIntervalSince1970)
            revision += 1
            if hours == 0 { save() }
        }
    }
    @ObservationIgnored private var lastSave = Date.distantPast
    private static var fileURL: URL { URL.applicationSupportDirectory.appending(path: "track.json") }
    private var url: URL { Self.fileURL }

    var points: [TrackPoint] { recorder.segments.flatMap { $0 } }

    init() {
        let h = UserDefaults.standard.object(forKey: "trackHours") as? Int ?? 6
        self.hours = h
        var rec = TrackRecorder(hours: h)
        let now = Date().timeIntervalSince1970
        if let d = try? Data(contentsOf: Self.fileURL) {
            if let decoded = try? JSONDecoder().decode(TrackRecorder.self, from: d) {
                rec = decoded
                rec.hours = h
                rec.trim(now: now)
            } else if let legacy = try? JSONDecoder().decode([LegacyPt].self, from: d) {
                rec.loadLegacy(legacy.map { TrackPoint(t: $0.t, lat: $0.lat, lon: $0.lon) }, now: now)
            }
        }
        self.recorder = rec
    }

    /// 每 0.5 s 调用；位置新鲜才交由 `TrackRecorder` 抽稀记点。
    func tick(_ snap: OwnShipSnapshot, mmsi: Int? = nil) {
        guard hours > 0, let p = snap.position, p.fresh else { return }
        let now = Date().timeIntervalSince1970
        let hdg = snap.heading?.fresh == true ? snap.heading?.value : nil
        if recorder.append(lat: p.value.latitude, lon: p.value.longitude, headingDeg: hdg, mmsi: mmsi, at: now) {
            revision += 1
            if Date().timeIntervalSince(lastSave) > 60 { save() }
        }
    }

    func clear() {
        recorder.clear()
        revision += 1
        save()
    }

    private func save() {
        lastSave = Date()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(recorder) { try? d.write(to: url, options: .atomic) }
    }
}
