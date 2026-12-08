import Foundation
import NaviCore

enum ReplayError: LocalizedError {
    case empty(skipped: Int)
    case unreadable(String)
    case tooLarge(megabytes: Int)
    var errorDescription: String? {
        switch self {
        case .tooLarge(let mb): "记录文件合计 \(mb) MB，超过 \(LogLimits.maxBytes / 1_048_576) MB 回放上限（请拆分或裁剪后再试）"
        case .empty(let n): "记录文件为空或格式无法识别（跳过 \(n) 行）"
        case .unreadable(let m): "无法读取记录文件：\(m)"
        }
    }
}

/// 日志回放引擎。严格以日志内 `RecordLine.monotonic` 作为仿真时钟（`simulatedTime`），倍速只改变「真实等待时间」，
/// 不改变融合 / OLS / Kalman 看到的时间间隔，所以 1× 与 10× 的结算结果一致。
///
/// 生命周期：`idle → loading → playing ⇄ paused → ended → idle`。
/// 解析在后台线程；seek 与循环重启前通过 `onReset` 请上层清空管线，再快速回灌 60 s 预滚数据（审核 S0-1 / S2-3 / S2-4）。
@MainActor
final class ReplayEngine {
    enum Phase: Equatable { case idle, loading, playing, paused, ended }

    private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { onPhase?(phase) } }
    }
    /// 回放时基是否生效：`now` 取 `simulatedTime`。`ended` / `paused` 保持冻结，避免时基突然切回本机时钟。
    var isTimebaseActive: Bool { phase == .playing || phase == .paused || phase == .ended }
    private(set) var simulatedTime: Double = 0
    var speed: Double { cursor.speed }
    var loop = false

    private var lines: [RecordLine] = []
    private var cursor = ReplayCursor(times: [])
    private var task: Task<Void, Never>?
    private var generation = 0
    private var lastPublish = ContinuousClock.now

    var onLine: ((RecordLine) -> Void)?
    /// seek / 循环重启前调用：上层应清空融合与目标库。
    var onReset: (() -> Void)?
    /// ≤ 4 Hz 的进度发布。
    var onProgress: (() -> Void)?
    var onPhase: ((Phase) -> Void)?

    // MARK: 进度（只读）

    var totalCount: Int { lines.count }
    var elapsedSeconds: Double { cursor.elapsedSeconds }
    var totalSeconds: Double { cursor.totalSeconds }
    var progress: Double { phase == .ended ? 1 : cursor.progress }
    /// 当前行的 UTC 文本（`RecordLine.utc`；纯文本日志无 UTC 时为 nil）。
    var currentUTC: String? {
        guard !lines.isEmpty else { return nil }
        let u = lines[min(max(0, cursor.index - 1), lines.count - 1)].utc
        return u.isEmpty ? nil : u
    }

    // MARK: 控制

    /// 后台读取并解析（多分卷按顺序串接），成功后自动开始播放。
    func start(urls: [URL], speed: Double, loop: Bool) async throws {
        stop()
        generation += 1
        let gen = generation
        phase = .loading
        self.loop = loop

        let parsed: (lines: [RecordLine], skipped: Int, format: RecordingFormat)
        do {
            parsed = try await Task.detached(priority: .userInitiated) { () throws -> ([RecordLine], Int, RecordingFormat) in
                var all: [RecordLine] = []
                var skipped = 0
                var format: RecordingFormat = .unknown
                // 体积门禁（审核 C-08）：多分卷合计超限即拒绝，不进入整份读入
                let total = urls.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
                guard total <= LogLimits.maxBytes else { throw ReplayError.tooLarge(megabytes: total / 1_048_576) }
                for u in urls {
                    let data: Data
                    do { data = try Data(contentsOf: u, options: .mappedIfSafe) } catch { throw ReplayError.unreadable(error.localizedDescription) }
                    var p = Recording.parseAny(String(decoding: data, as: UTF8.self))
                    skipped += p.skipped
                    if format == .unknown { format = p.format }
                    // 多卷串接：后一卷起点不得早于前一卷终点，否则整体平移（保证时间轴单调）
                    if let last = all.last?.monotonic, let first = p.lines.first?.monotonic, first < last {
                        let shift = last - first
                        p.lines = p.lines.map { var l = $0; l.monotonic += shift; return l }
                    }
                    all.append(contentsOf: p.lines)
                }
                return (all, skipped, format)
            }.value
        } catch {
            if gen == generation { phase = .idle }
            throw error
        }
        guard gen == generation else { throw CancellationError() }     // 加载期间用户已停止
        guard !parsed.lines.isEmpty else { phase = .idle; throw ReplayError.empty(skipped: parsed.skipped) }

        lines = parsed.lines
        cursor = ReplayCursor(times: parsed.lines.map(\.monotonic), speed: speed)
        simulatedTime = lines[0].monotonic
        phase = .playing
        publish(force: true)
        runLoop()
    }

    func setSpeed(_ newSpeed: Double) {
        cursor.speed = newSpeed
        if phase == .playing { task?.cancel(); runLoop() }
        publish(force: true)
    }

    func togglePause() {
        switch phase {
        case .playing:
            task?.cancel(); task = nil
            phase = .paused
        case .paused:
            phase = .playing
            runLoop()
        default: break
        }
        publish(force: true)
    }

    /// 跳到日志时间轴 fraction∈[0,1]：清管线 → 快速回灌目标前 60 s → 继续（暂停状态保持暂停）。
    func seek(fraction: Double) {
        guard isTimebaseActive, !lines.isEmpty else { return }
        let wasPaused = phase == .paused
        task?.cancel(); task = nil
        let r = cursor.seek(fraction: fraction)
        onReset?()
        phase = wasPaused ? .paused : .playing
        simulatedTime = lines[min(r.preRollStart, lines.count - 1)].monotonic
        let gen = generation
        task = Task { [weak self] in
            guard let self else { return }
            await self.injectFast(from: r.preRollStart, to: r.target, generation: gen)
            guard !Task.isCancelled, gen == self.generation else { return }
            self.cursor.jump(to: r.target)
            self.publish(force: true)
            if self.phase == .playing { await self.playLoop(generation: gen) }
        }
    }

    func stop() {
        task?.cancel(); task = nil
        generation += 1
        lines = []
        cursor = ReplayCursor(times: [])
        simulatedTime = 0
        phase = .idle
    }

    // MARK: 播放循环

    private func runLoop() {
        task?.cancel()
        let gen = generation
        task = Task { [weak self] in await self?.playLoop(generation: gen) }
    }

    /// 在当前 Task 内持续播放，直到取消 / 结束。先 peek 取出下一行与应等待的秒数，睡完再 advance 并投递。
    private func playLoop(generation gen: Int) async {
        var owed = 0.0
        while !Task.isCancelled, gen == generation {
            guard let step = cursor.peek() else {
                if loop, !lines.isEmpty {
                    onReset?()
                    cursor.jump(to: 0)
                    simulatedTime = lines[0].monotonic
                    owed = 0
                    await Task.yield()
                    continue
                }
                phase = .ended
                publish(force: true)
                return
            }
            owed += step.sleep
            // 小于 4 ms 的间隔累积后再睡，避免数百行 / 秒的高倍速下每行都挂起一次；长间隔睡眠中同步推进仿真时钟以真实呈现过期
            if owed >= 0.004 {
                let wait = owed; owed = 0
                let targetSim = lines[step.index].monotonic
                let startSim = simulatedTime
                if wait > 0.12, targetSim > startSim + 0.2 {
                    let steps = max(2, Int(ceil(wait / 0.1)))
                    let dtWall = wait / Double(steps)
                    let dtSim = (targetSim - startSim) / Double(steps)
                    for k in 1...steps {
                        try? await Task.sleep(for: .seconds(dtWall))
                        if Task.isCancelled || gen != generation { return }
                        simulatedTime = startSim + dtSim * Double(k)
                    }
                } else {
                    try? await Task.sleep(for: .seconds(wait))
                    if Task.isCancelled || gen != generation { return }
                }
            }
            cursor.advance()
            deliver(step.index)
        }
    }

    private func deliver(_ i: Int) {
        let line = lines[i]
        simulatedTime = line.monotonic
        onLine?(line)
        publish(force: false)
    }

    /// 无睡眠回灌 [from, to)：每 200 行让出一次主线程。
    private func injectFast(from: Int, to: Int, generation gen: Int) async {
        var n = 0
        var i = from
        while i < to, i < lines.count {
            if Task.isCancelled || gen != generation { return }
            deliver(i)
            i += 1; n += 1
            if n % 200 == 0 { await Task.yield() }
        }
    }

    private func publish(force: Bool) {
        let now = ContinuousClock.now
        guard force || now - lastPublish >= .milliseconds(250) else { return }
        lastPublish = now
        onProgress?()
    }
}
