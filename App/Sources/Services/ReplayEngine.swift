import Foundation
import NaviCore

/// 回放引擎：严格使用日志内 `RecordLine.monotonic` 作为物理仿真时间戳，保证 1× / 2× / 4× / 10× 倍速下 OLS / Kalman / 速率统计与 1× 逐帧一致。
@MainActor
final class ReplayEngine {
    private var task: Task<Void, Never>?
    private var items: [ReplaySchedule.Item] = []
    private var lines: [RecordLine] = []
    private var cursor = 0
    private(set) var speed: Double = 1.0
    private(set) var isPlaying = false
    private(set) var isPaused = false
    private(set) var simulatedTime: Double = 0

    var onLine: ((RecordLine) -> Void)?
    var onProgress: ((_ index: Int, _ total: Int, _ progress: Double) -> Void)?
    var onFinished: (() -> Void)?

    var totalCount: Int { lines.count }
    var currentIndex: Int { cursor }

    func start(url: URL, speed: Double) throws {
        stop()
        let text = try String(contentsOf: url, encoding: .utf8)
        let parsed = Recording.parse(text)
        guard !parsed.lines.isEmpty else {
            throw NSError(domain: "ReplayEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "记录文件为空或格式不对（跳过 \(parsed.skipped) 行）"])
        }
        self.lines = parsed.lines
        self.speed = max(0.25, speed)
        self.cursor = 0
        self.isPaused = false
        self.isPlaying = true
        self.simulatedTime = parsed.lines.first?.monotonic ?? 0
        runLoop()
    }

    func setSpeed(_ newSpeed: Double) {
        speed = max(0.25, newSpeed)
        if isPlaying && !isPaused {
            task?.cancel()
            runLoop()
        }
    }

    func togglePause() {
        guard isPlaying else { return }
        isPaused.toggle()
        if isPaused {
            task?.cancel()
            task = nil
        } else {
            runLoop()
        }
    }

    /// 跳转到指定比例位置 [0, 1]（重置后快进或从该点继续）。
    func seek(fraction: Double) {
        guard !lines.isEmpty else { return }
        let idx = max(0, min(lines.count - 1, Int((fraction * Double(lines.count - 1)).rounded())))
        task?.cancel()
        cursor = idx
        simulatedTime = lines[idx].monotonic
        onProgress?(cursor, lines.count, Double(cursor) / Double(max(1, lines.count - 1)))
        if isPlaying && !isPaused { runLoop() }
    }

    func stop() {
        task?.cancel()
        task = nil
        isPlaying = false
        isPaused = false
        lines = []
        cursor = 0
    }

    private func runLoop() {
        let total = lines.count
        let spd = speed
        task = Task { [weak self] in
            while let self, !Task.isCancelled, self.cursor < total {
                let idx = self.cursor
                let line = self.lines[idx]
                if idx > 0 {
                    let rawDt = max(0, line.monotonic - self.lines[idx - 1].monotonic)
                    // 单步睡眠截断为 2.0 s，避免录制期间曾断流导致长时间卡死
                    let sleepDt = min(2.0, rawDt / spd)
                    if sleepDt > 0.001 {
                        try? await Task.sleep(for: .seconds(sleepDt))
                        if Task.isCancelled { return }
                    }
                }
                self.simulatedTime = line.monotonic
                self.onLine?(line)
                self.cursor = idx + 1
                self.onProgress?(self.cursor, total, Double(self.cursor) / Double(max(1, total)))
            }
            guard let self, !Task.isCancelled else { return }
            self.isPlaying = false
            self.onFinished?()
        }
    }
}
