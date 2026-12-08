import Foundation
import Observation
import NaviCore

/// 「录制数据」：把收到的每一行原始语句写入 `.nmealog`。
/// - 开关 `enabled` 持久化且**独立于连接**：断线、换源、后台重连期间保持开启，有新数据即续写（审核 S1-3）。
/// - 文件 I/O 全在 `RecordingFileWriter` 的专用队列，主线程只入队（审核 S1-2）。
/// - 日志回放期间暂停录制，回放结束后下一行实时数据会新开一个会话文件。
@MainActor
@Observable
final class LogRecorder {
    static let retentionDays: Double = 30
    private static let enabledKey = "recordData"

    static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "NaviCopilot/recordings", directoryHint: .isDirectory)
    }

    /// 用户的「录制数据」开关。
    var enabled: Bool {
        didSet {
            guard oldValue != enabled else { return }
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            if enabled { lastError = nil } else { closeFile() }
        }
    }
    private(set) var isWriting = false
    private(set) var fileName: String?
    private(set) var startedAt: Date?
    private(set) var bytes: UInt64 = 0
    private(set) var lines = 0
    private(set) var pausedForReplay = false
    var lastError: String?

    @ObservationIgnored private var writer: RecordingFileWriter?
    @ObservationIgnored private var fileOpen = false

    init() {
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    // MARK: 热路径

    /// 每收到一行调用一次（主线程）。未开启 / 回放中 / 写盘失败时直接返回。
    func record(monotonic: Double, source: String, raw: String) {
        guard enabled, !pausedForReplay else { return }
        if !fileOpen { openFile() }
        guard fileOpen else { return }
        writer?.write(monotonic: monotonic, source: source, raw: raw)
    }

    // MARK: 生命周期

    /// 回放开始：关闭当前文件并暂停录制。
    func pauseForReplay() {
        pausedForReplay = true
        closeFile()
    }

    /// 回放结束：允许继续录制（下一行实时数据新开会话）。
    func resumeAfterReplay() { pausedForReplay = false }

    /// 进后台 / 退出前：立即落盘并 fsync。
    func sync() { writer?.sync() }

    /// 2 Hz 与界面同步写入统计（只在值变化时才赋值，减少无谓的观察失效）。
    func refreshStats() {
        guard let st = writer?.status, fileOpen else { return }
        if st.totalBytes != bytes { bytes = st.totalBytes }
        if st.lines != lines { lines = st.lines }
        if st.fileName != fileName { fileName = st.fileName }
        if !isWriting { isWriting = true }
    }

    private func openFile() {
        purgeExpired()
        let w = RecordingFileWriter(config: .init(
            directory: Self.directory,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
        w.onError = { [weak self] msg in
            Task { @MainActor in self?.handleFailure(msg) }
        }
        do {
            _ = try w.start(baseName: RecordingFileName.baseName(for: .now))
            writer = w; fileOpen = true
            startedAt = w.status.startedAt; fileName = w.status.fileName
            bytes = w.status.totalBytes; lines = 0
            isWriting = true; lastError = nil
        } catch {
            handleFailure((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func closeFile() {
        writer?.stop()
        writer = nil; fileOpen = false
        isWriting = false; fileName = nil; startedAt = nil; bytes = 0; lines = 0
    }

    /// 写盘失败（空间不足 / I/O 错误）：关闭并把开关置回关闭，界面显示错误（审核 S2-2：不再出现「界面显示录制中、实际已停」）。
    private func handleFailure(_ message: String) {
        closeFile()
        lastError = message
        if enabled {
            UserDefaults.standard.set(false, forKey: Self.enabledKey)
            enabled = false   // didSet 因 oldValue 不同再次执行 closeFile，无副作用
            lastError = message
        }
    }

    // MARK: 清理

    /// 删除超过 30 天的**自动录制**文件；用户导入的文件（`Imported_` 前缀）永不自动清理。
    func purgeExpired(days: Double = retentionDays) {
        let cutoff = Date().addingTimeInterval(-days * 86400)
        let urls = (try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for u in urls where u.lastPathComponent.hasPrefix(RecordingFileName.recordedPrefix) {
            if let mod = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, mod < cutoff {
                try? FileManager.default.removeItem(at: u)
            }
        }
    }
}
