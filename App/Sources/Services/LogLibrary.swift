import Foundation
import Observation
import NaviCore

/// 日志库里的一个「会话」：自动录制的多个分卷合成一条；导入的文件各自独立。
struct LogSession: Identifiable, Equatable {
    let id: String
    var title: String
    var files: [URL]
    var bytes: Int64
    var modified: Date
    var isNative: Bool
    var isImported: Bool
    /// 文件名 + 大小 + 修改时间的指纹：变化即需重算摘要。
    var stamp: String
    var summary: RecordingSummary?

    var partCount: Int { files.count }
}

/// 「日志与回放」的文件管理：扫描、导入、重命名、删除。摘要（起止时间 / 时长）只读文件首尾各 8 KiB，在后台线程完成。
@MainActor
@Observable
final class LogLibrary {
    private(set) var sessions: [LogSession] = []
    var message: String?
    @ObservationIgnored private var summaryCache: [String: (stamp: String, summary: RecordingSummary)] = [:]
    @ObservationIgnored private var summaryTask: Task<Void, Never>?

    private var directory: URL { LogRecorder.directory }

    // MARK: 扫描

    func reload() {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []

        struct Entry { var url: URL; var size: Int64; var mod: Date; var part: Int }
        var groups: [String: (native: Bool, entries: [Entry])] = [:]
        for u in urls {
            guard let parsed = RecordingFileName.parse(u.lastPathComponent) else { continue }
            let rv = try? u.resourceValues(forKeys: Set(keys))
            let e = Entry(url: u, size: Int64(rv?.fileSize ?? 0), mod: rv?.contentModificationDate ?? .distantPast, part: parsed.part)
            // 原生分卷按基名合并；导入文件按完整文件名各自成会话
            let key = parsed.isNative ? "n:" + parsed.base : "f:" + u.lastPathComponent
            groups[key, default: (parsed.isNative, [])].entries.append(e)
        }

        var out: [LogSession] = []
        for (key, g) in groups {
            let sorted = g.entries.sorted { $0.part < $1.part }
            let first = sorted[0].url.lastPathComponent
            let title: String = {
                if g.native, let p = RecordingFileName.parse(first) { return p.base }
                return (first as NSString).deletingPathExtension
            }()
            let imported = first.hasPrefix(RecordingFileName.importedPrefix)
            let stamp = sorted.map { "\($0.url.lastPathComponent):\($0.size):\($0.mod.timeIntervalSince1970)" }.joined(separator: "|")
            var s = LogSession(id: key, title: title, files: sorted.map(\.url), bytes: sorted.reduce(0) { $0 + $1.size },
                               modified: sorted.map(\.mod).max() ?? .distantPast, isNative: g.native, isImported: imported, stamp: stamp, summary: nil)
            if let c = summaryCache[key], c.stamp == stamp { s.summary = c.summary }
            out.append(s)
        }
        sessions = out.sorted { $0.modified > $1.modified }
        computeMissingSummaries()
    }

    private func computeMissingSummaries() {
        let todo = sessions.filter { $0.summary == nil }
        guard !todo.isEmpty else { return }
        summaryTask?.cancel()
        let jobs = todo.map { ($0.id, $0.files, $0.bytes) }
        summaryTask = Task { [weak self] in
            let results: [(String, RecordingSummary)] = await Task.detached(priority: .utility) {
                var r: [(String, RecordingSummary)] = []
                for (id, files, bytes) in jobs {
                    if Task.isCancelled { break }
                    guard let first = files.first, let last = files.last,
                          let h = Self.readHeadTail(first), let t = Self.readHeadTail(last) else { continue }
                    var s = RecordingSummary.summarize(head: h.head, tail: t.tail, byteCount: t.size)
                    s.byteCount = Int(bytes)
                    r.append((id, s))
                }
                return r
            }.value
            guard let self, !Task.isCancelled else { return }
            for (id, s) in results {
                if let i = self.sessions.firstIndex(where: { $0.id == id }) {
                    self.sessions[i].summary = s
                    self.summaryCache[id] = (self.sessions[i].stamp, s)
                }
            }
        }
    }

    nonisolated static func readHeadTail(_ url: URL, window: Int = 8192) -> (head: String, tail: String, size: Int)? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let end = try? h.seekToEnd() else { return nil }
        let size = Int(end)
        try? h.seek(toOffset: 0)
        let head = (try? h.read(upToCount: window)) ?? Data()
        try? h.seek(toOffset: UInt64(max(0, size - window)))
        let tail = (try? h.read(upToCount: window)) ?? Data()
        return (String(decoding: head, as: UTF8.self), String(decoding: tail, as: UTF8.self), size)
    }

    // MARK: 导入 / 重命名 / 删除

    /// 把文件选择器返回的文件拷进日志目录（`Imported_` 前缀，永不被 30 天清理）。
    func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        guard RecordingFileName.knownExtensions.contains(ext) else {
            message = "不支持的文件类型 .\(ext)（支持 .nmealog / .log / .nmea / .txt）"; return
        }
        do {
            // 体积门禁（审核 C-08）：回放要整份读入内存，超过上限的文件在导入时就拒绝
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= LogLimits.maxBytes else {
                message = String(format: "文件 %.0f MB 超过 %d MB 上限，已拒绝（请先拆分或裁剪）", Double(size) / 1_048_576, LogLimits.maxBytes / 1_048_576); return
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // 先试读：只读开头 64 KB 确认确实是可识别的日志，避免把无关文件塞进库，也不映射整份文件
            guard let ht = Self.readHeadTail(url, window: 64 * 1024) else { message = "无法读取该文件"; return }
            let probe = Recording.parseAny(ht.head)
            guard probe.format != .unknown, !probe.lines.isEmpty else {
                message = "无法识别该文件：不是 NMEA 记录（需 .nmealog、带毫秒时间戳的日志，或纯 NMEA 文本）"; return
            }
            let stem = RecordingFileName.sanitized(url.deletingPathExtension().lastPathComponent) ?? "log"
            var dest = directory.appending(path: "\(RecordingFileName.importedPrefix)\(stem).\(ext)")
            var n = 1
            while FileManager.default.fileExists(atPath: dest.path) {
                n += 1; dest = directory.appending(path: "\(RecordingFileName.importedPrefix)\(stem)_\(n).\(ext)")
            }
            try FileManager.default.copyItem(at: url, to: dest)
            message = "已导入「\(dest.lastPathComponent)」（\(Self.formatName(probe.format))，\(probe.lines.count)+ 行）"
            reload()
        } catch {
            message = "导入失败：\(error.localizedDescription)"
        }
    }

    static func formatName(_ f: RecordingFormat) -> String {
        switch f {
        case .naviLog: "本 App 记录格式"
        case .epochMillisLog: "毫秒时间戳日志"
        case .plainNMEA: "纯 NMEA 文本（按 1 Hz 定位语句合成时间）"
        case .unknown: "未知格式"
        }
    }

    func delete(_ s: LogSession) {
        for u in s.files { try? FileManager.default.removeItem(at: u) }
        summaryCache[s.id] = nil
        reload()
    }

    func rename(_ s: LogSession, to newName: String) {
        guard var base = RecordingFileName.sanitized(newName) else { message = "名称无效"; return }
        if s.isNative {
            // 原生会话保持 NaviCopilot_ 前缀，才能继续被识别为自动录制（受 30 天清理管理）
            if !base.hasPrefix(RecordingFileName.recordedPrefix) { base = RecordingFileName.recordedPrefix + base }
        }
        let fm = FileManager.default
        var moves: [(URL, URL)] = []
        for u in s.files {
            guard let p = RecordingFileName.parse(u.lastPathComponent) else { continue }
            let newFile: String = s.isNative
                ? RecordingFileName.partFileName(base: base, part: p.part)
                : "\(base).\(u.pathExtension)"
            let dest = directory.appending(path: newFile)
            if dest != u, fm.fileExists(atPath: dest.path) { message = "已存在同名记录「\(newFile)」"; return }
            moves.append((u, dest))
        }
        do {
            for (a, b) in moves where a != b { try fm.moveItem(at: a, to: b) }
            summaryCache[s.id] = nil
            reload()
        } catch { message = "重命名失败：\(error.localizedDescription)"; reload() }
    }
}

/// 日志导入 / 回放的体积上限（审核 C-08）：回放当前整份读入并解析，超限易 OOM；流式回放见后续阶段。
enum LogLimits {
    static let maxBytes = 100 * 1_048_576
}
