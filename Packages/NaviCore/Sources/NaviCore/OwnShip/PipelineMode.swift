import Foundation

/// 管线运行模式：实船 / 演示船 / 日志回放。
/// 只有 `.live` 才允许产生持久化与实船告警副作用（本船档案、历史轨迹、航线进度、走锚与 ROT 声音、录制）。
/// 这是 App 层各处「是否可写」判定的唯一来源，避免每处各自拼 `!demoRunning && !replaying`（审核 C-01）。
public enum PipelineMode: Sendable, Equatable {
    case live, demo, replay

    /// 是否允许写入持久化存储 / 触发实船告警。
    public var allowsLiveSideEffects: Bool { self == .live }
}

/// 本船档案「沿用上次船舶」回退的时间窗判定（审核 C-02）。
/// 引航员换船后若插头尚未收到本船 VDO，不得无限期沿用上一艘船的尺寸 / 吃水。
public enum OwnShipFallback {
    /// 默认时间窗：12 h。超出则视为已换船，回退无效，靠泊走「未评估」。
    public static let defaultWindowSeconds: Double = 12 * 3600

    public static func allowed(lastSeenUnix: Double, nowUnix: Double, window: Double = defaultWindowSeconds) -> Bool {
        guard lastSeenUnix.isFinite, nowUnix.isFinite, window > 0 else { return false }
        let age = nowUnix - lastSeenUnix
        // 负时龄（系统时钟回拨 / 档案时间戳在未来）不可信，一律拒绝
        return age >= 0 && age <= window
    }
}

/// 锚更位置失效监视：位置持续无效超过宽限期即进入「数据丢失」，可确认静音，位置恢复自动复位。
/// 纯值状态机，时间由调用方以单调秒传入，便于 `swift test`（审核 C-03）。
public struct AnchorLossMonitor: Sendable, Equatable {
    public static let defaultGraceSeconds: Double = 10

    public let graceSeconds: Double
    private var invalidSince: Double?
    public private(set) var lost = false
    public private(set) var acknowledged = false

    public init(graceSeconds: Double = AnchorLossMonitor.defaultGraceSeconds) {
        self.graceSeconds = graceSeconds
    }

    public mutating func update(positionValid: Bool, at t: Double) {
        guard !positionValid else { reset(); return }
        if invalidSince == nil { invalidSince = t }
        if let s = invalidSince, t - s >= graceSeconds { lost = true }
    }

    /// 只有已进入「数据丢失」时确认才有意义；宽限期内的确认忽略，避免提前吞掉随后的告警。
    public mutating func acknowledge() { if lost { acknowledged = true } }

    public mutating func reset() { invalidSince = nil; lost = false; acknowledged = false }

    /// 是否应当发声 / 持续提示。
    public var shouldAlert: Bool { lost && !acknowledged }
}
