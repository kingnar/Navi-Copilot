import Foundation
import NaviCore

/// 原始语句录制器：复用单调时间戳与共享 ISO8601 格式化器，支持 20 MB 自动分卷与 30 天过期清理（SPEC）。
@MainActor
final class LogRecorder {
    static let maxFileBytes: UInt64 = 20 * 1024 * 1024
    static let retentionDays: Double = 30

    private(set) var recording = false
    private(set) var currentFileName: String?
    private var handle: FileHandle?
    private var currentURL: URL?
    private var writtenBytes: UInt64 = 0
    private var partIndex = 1
    private var baseStamp = ""
    private var linesSinceFlush = 0

    private let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "NaviCopilot/recordings", directoryHint: .isDirectory)
    }

    func start() {
        stop()
        purgeExpired()
        baseStamp = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "")
        partIndex = 1
        openNewPart()
    }

    func stop() {
        try? handle?.synchronize()
        try? handle?.close()
        handle = nil
        currentURL = nil
        recording = false
        writtenBytes = 0
        linesSinceFlush = 0
    }

    func write(monotonic: Double, source: String, raw: String) {
        guard recording, let h = handle else { return }
        let line = RecordLine(monotonic: monotonic, utc: isoFormatter.string(from: .now), source: source, raw: raw)
        let data = Data((line.encoded() + "\n").utf8)
        do {
            try h.write(contentsOf: data)
            writtenBytes += UInt64(data.count)
            linesSinceFlush += 1
            if linesSinceFlush >= 20 {
                try? h.synchronize()
                linesSinceFlush = 0
            }
            if writtenBytes >= Self.maxFileBytes {
                rotate()
            }
        } catch {
            stop()
        }
    }

    func listFiles() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
        return urls.filter { $0.pathExtension == "nmealog" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func purgeExpired(days: Double = retentionDays) {
        let cutoff = Date().addingTimeInterval(-days * 86400)
        for u in listFiles() {
            if let mod = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, mod < cutoff {
                try? FileManager.default.removeItem(at: u)
            }
        }
    }

    private func rotate() {
        try? handle?.synchronize()
        try? handle?.close()
        handle = nil
        partIndex += 1
        openNewPart()
    }

    private func openNewPart() {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let suffix = partIndex > 1 ? "_p\(partIndex)" : ""
        let url = Self.directory.appending(path: "\(baseStamp)\(suffix).nmealog")
        FileManager.default.createFile(atPath: url.path, contents: Data("# NaviCopilot 记录：单调秒\tUTC\t来源\t原始语句\n".utf8))
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        currentURL = url
        writtenBytes = 0
        linesSinceFlush = 0
        recording = handle != nil
        currentFileName = recording ? url.lastPathComponent : nil
    }
}
