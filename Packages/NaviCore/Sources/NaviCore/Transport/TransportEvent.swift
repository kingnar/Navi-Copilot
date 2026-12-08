import Foundation

public enum TransportEvent: Sendable, Equatable {
    case connecting
    case connected
    case data([UInt8])
    /// 已连接但超过看门狗时间没有数据。
    case silent(seconds: Double)
    case disconnected(reason: String)
    /// iOS「本地网络」权限被拒，需引导用户去设置。
    case localNetworkDenied
}

/// 线程安全的小盒子，供网络回调与任务共享可变状态。
final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    func with<R>(_ body: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return body(&v) }
}

/// 传输层事件流的缓冲上限（审核 C-12）：单块通常 ≤ 2 KB，4096 块 ≈ 数 MB，足够吸收主线程短暂卡顿。
public enum TransportBuffer {
    public static let limit = 4096
}
