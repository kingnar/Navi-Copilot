import Foundation

/// 记录文件命名：会话基名 + 分卷后缀（`<base>.nmealog`、`<base>_p2.nmealog` …）。
public enum RecordingFileName {
    public static let recordedPrefix = "NaviCopilot_"
    public static let importedPrefix = "Imported_"
    public static let nativeExtension = "nmealog"
    /// 日志库可识别的扩展名（含从其他软件导入的 .log / .nmea / .txt）。
    public static let knownExtensions: Set<String> = ["nmealog", "log", "nmea", "txt"]

    /// `NaviCopilot_yyyyMMdd_HHmmssZ`（UTC，避免时区歧义）。
    public static func baseName(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyyMMdd_HHmmss"
        return recordedPrefix + f.string(from: date) + "Z"
    }

    public static func partFileName(base: String, part: Int) -> String {
        part <= 1 ? "\(base).\(nativeExtension)" : "\(base)_p\(part).\(nativeExtension)"
    }

    /// 解析文件名 → (会话基名, 分卷号)。只有原生 `.nmealog` 才按 `_pN` 识别分卷；其他扩展名一律视为独立文件。
    public static func parse(_ fileName: String) -> (base: String, part: Int, isNative: Bool)? {
        let ns = fileName as NSString
        let ext = ns.pathExtension.lowercased()
        guard knownExtensions.contains(ext) else { return nil }
        let stem = ns.deletingPathExtension
        guard ext == nativeExtension else { return (stem, 1, false) }
        if let r = stem.range(of: #"_p(\d+)$"#, options: .regularExpression),
           let n = Int(stem[r].dropFirst(2)), n >= 2 {
            return (String(stem[..<r.lowerBound]), n, true)
        }
        return (stem, 1, true)
    }

    /// 清理文件名中不允许的字符（重命名用）；结果为空返回 nil。
    public static func sanitized(_ name: String) -> String? {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\0").union(.controlCharacters)
        let cleaned = name.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespaces)
        let noDots = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return noDots.isEmpty ? nil : String(noDots.prefix(80))
    }
}

/// 录制写盘器。所有文件 I/O 在专用串行队列，调用方（主线程）只入队、不阻塞；
/// 每 `flushEveryLines` 行或 `flushInterval` 秒批量落盘，仅分卷 / 停止 / 进后台时 `fsync`（审核 S1-2：旧实现主线程每 20 行 fsync）。
public final class RecordingFileWriter: @unchecked Sendable {
    public struct Config: Sendable {
        public var directory: URL
        public var maxFileBytes: UInt64
        public var flushEveryLines: Int
        public var flushInterval: TimeInterval
        /// 可用空间低于此值拒绝开始 / 分卷时自动停止（字节）。
        public var minFreeBytes: Int64
        public var appVersion: String
        public init(directory: URL, maxFileBytes: UInt64 = 20 * 1024 * 1024, flushEveryLines: Int = 20,
                    flushInterval: TimeInterval = 1.0, minFreeBytes: Int64 = 200 * 1024 * 1024, appVersion: String = "") {
            self.directory = directory; self.maxFileBytes = maxFileBytes; self.flushEveryLines = flushEveryLines
            self.flushInterval = flushInterval; self.minFreeBytes = minFreeBytes; self.appVersion = appVersion
        }
    }

    public struct Status: Sendable, Equatable {
        public var sessionBase: String?
        public var fileName: String?
        public var part = 1
        public var totalBytes: UInt64 = 0
        public var lines = 0
        public var startedAt: Date?
        public var error: String?
        public var isOpen: Bool { fileName != nil }
        public init() {}
    }

    public enum WriterError: Error, Equatable, LocalizedError {
        case lowDiskSpace(freeMB: Int)
        case io(String)
        public var errorDescription: String? {
            switch self {
            case .lowDiskSpace(let mb): "可用存储空间不足（剩 \(mb) MB），已停止录制"
            case .io(let m): "写入记录文件失败：\(m)"
            }
        }
    }

    private let cfg: Config
    private let queue = DispatchQueue(label: "navi.recording.writer", qos: .utility)
    private let lock = NSLock()
    private var _status = Status()
    private var _onError: (@Sendable (String) -> Void)?

    // 以下仅在 queue 上访问
    private var handle: FileHandle?
    private var buffer = Data()
    private var bufferedLines = 0
    private var writtenBytes: UInt64 = 0
    private var base = ""
    private var part = 1
    private var flushScheduled = false
    private var iso: ISO8601DateFormatter?

    public init(config: Config) { self.cfg = config }

    public var status: Status { lock.lock(); defer { lock.unlock() }; return _status }
    public var onError: (@Sendable (String) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _onError }
        set { lock.lock(); _onError = newValue; lock.unlock() }
    }

    private func mutate(_ body: (inout Status) -> Void) { lock.lock(); body(&_status); lock.unlock() }

    // MARK: 控制

    /// 同步创建首个分卷（便于立刻把错误反馈给界面）。返回实际会话基名（同名已存在则自动加 `_2`、`_3`）。
    @discardableResult
    public func start(baseName: String, startedAt: Date = Date()) throws -> String {
        try queue.sync {
            closeLocked(sync: true)
            try FileManager.default.createDirectory(at: cfg.directory, withIntermediateDirectories: true)
            try checkFreeSpace()
            let unique = uniqueBase(baseName)
            base = unique; part = 1
            mutate { $0 = Status(); $0.sessionBase = unique; $0.startedAt = startedAt }
            try openPart()
            return unique
        }
    }

    /// 追加一行（异步入队，立即返回）。`wallClock` 由调用方在到达时刻取，格式化在写盘队列完成。
    public func write(monotonic: Double, source: String, raw: String, wallClock: Date = Date()) {
        queue.async { [self] in
            guard handle != nil else { return }
            if iso == nil {
                let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; iso = f
            }
            let rec = RecordLine(monotonic: monotonic, utc: iso!.string(from: wallClock), source: source, raw: raw)
            buffer.append(Data((rec.encoded() + "\n").utf8))
            bufferedLines += 1
            mutate { $0.lines += 1 }
            if bufferedLines >= cfg.flushEveryLines { flushLocked(sync: false) }
            else if !flushScheduled {
                flushScheduled = true
                queue.asyncAfter(deadline: .now() + cfg.flushInterval) { [self] in
                    flushScheduled = false
                    if bufferedLines > 0 { flushLocked(sync: false) }
                }
            }
        }
    }

    /// 立即落盘并 fsync（进后台前调用）。
    public func sync() { queue.async { [self] in flushLocked(sync: true) } }

    /// 停止并返回最终状态。
    @discardableResult
    public func stop() -> Status {
        queue.sync { closeLocked(sync: true) }
        mutate { $0.fileName = nil }
        return status
    }

    // MARK: 内部（queue 上）

    private func fileURL(part p: Int) -> URL {
        cfg.directory.appending(path: RecordingFileName.partFileName(base: base, part: p))
    }

    private func uniqueBase(_ wanted: String) -> String {
        let fm = FileManager.default
        func taken(_ b: String) -> Bool {
            fm.fileExists(atPath: cfg.directory.appending(path: RecordingFileName.partFileName(base: b, part: 1)).path)
            || fm.fileExists(atPath: cfg.directory.appending(path: RecordingFileName.partFileName(base: b, part: 2)).path)
        }
        var cand = wanted, n = 1
        while taken(cand) { n += 1; cand = "\(wanted)_\(n)" }
        return cand
    }

    private func checkFreeSpace() throws {
        guard cfg.minFreeBytes > 0,
              let free = try? cfg.directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        else { return }
        if free < cfg.minFreeBytes { throw WriterError.lowDiskSpace(freeMB: Int(free / 1_048_576)) }
    }

    private func openPart() throws {
        let url = fileURL(part: part)
        let startedUTC = status.startedAt.map { ISO8601DateFormatter().string(from: $0) } ?? ""
        let header = "# NaviCopilot 记录 v2｜App \(cfg.appVersion)｜起始 UTC \(startedUTC)｜分卷 \(part)\n# 单调秒\tUTC\t来源\t原始语句\n"
        guard FileManager.default.createFile(atPath: url.path, contents: Data(header.utf8)) else {
            throw WriterError.io("无法创建 \(url.lastPathComponent)")
        }
        do {
            let h = try FileHandle(forWritingTo: url)
            _ = try h.seekToEnd()
            handle = h
        } catch { throw WriterError.io(error.localizedDescription) }
        writtenBytes = UInt64(header.utf8.count)
        buffer.removeAll(keepingCapacity: true); bufferedLines = 0
        let size = writtenBytes
        mutate { $0.fileName = url.lastPathComponent; $0.part = part; $0.totalBytes += size; $0.error = nil }
    }

    private func flushLocked(sync: Bool) {
        guard let h = handle else { return }
        do {
            if !buffer.isEmpty {
                try h.write(contentsOf: buffer)
                let n = UInt64(buffer.count)
                writtenBytes += n
                mutate { $0.totalBytes += n }
                buffer.removeAll(keepingCapacity: true); bufferedLines = 0
            }
            if sync { try h.synchronize() }
            if writtenBytes >= cfg.maxFileBytes { try rotateLocked() }
        } catch {
            fail(error)
        }
    }

    private func rotateLocked() throws {
        try? handle?.synchronize()
        try? handle?.close()
        handle = nil
        try checkFreeSpace()
        part += 1
        try openPart()
    }

    private func closeLocked(sync: Bool) {
        if handle != nil, !buffer.isEmpty { try? handle?.write(contentsOf: buffer) }
        if sync { try? handle?.synchronize() }
        try? handle?.close()
        handle = nil
        buffer.removeAll(keepingCapacity: true); bufferedLines = 0
    }

    private func fail(_ error: Error) {
        closeLocked(sync: false)
        let msg = (error as? WriterError)?.errorDescription ?? WriterError.io(error.localizedDescription).errorDescription ?? "写入失败"
        mutate { $0.error = msg; $0.fileName = nil }
        let cb = onError
        cb?(msg)
    }
}
