import Foundation
import Network

public struct TCPSourceConfig: Sendable {
    public var host: String
    public var port: UInt16
    /// `.waiting` 不会自行失败，必须自设连接超时。
    public var connectTimeout: Double = 8
    /// 已连接但无数据的看门狗。
    public var silenceTimeout: Double = 5
    public var backoffInitial: Double = 1
    public var backoffMax: Double = 30
    public init(host: String, port: UInt16) { self.host = host; self.port = port }

    /// 私网地址强制走 WiFi 接口（避开蜂窝与 VPN 接管）；回环（模拟器验收）与公网不加约束。
    public var requiresWiFi: Bool { DevicePresets.isPrivateIPv4(host) && !DevicePresets.isLoopback(host) }
}

public enum TCPSource {
    /// 返回事件流：连接、数据、静默、断开；断开后按指数退避自动重连，直到流被取消。
    public static func events(_ cfg: TCPSourceConfig) -> AsyncStream<TransportEvent> {
        AsyncStream { cont in
            let task = Task {
                var backoff = cfg.backoffInitial
                while !Task.isCancelled {
                    cont.yield(.connecting)
                    let reason = await runOnce(cfg, cont)
                    if Task.isCancelled { break }
                    if let reason { cont.yield(reason) }
                    try? await Task.sleep(for: .seconds(backoff))
                    backoff = min(cfg.backoffMax, backoff * 2)
                }
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    /// 一次连接生命周期；返回要上报的断开事件。
    private static func runOnce(_ cfg: TCPSourceConfig, _ cont: AsyncStream<TransportEvent>.Continuation) async -> TransportEvent? {
        guard let port = NWEndpoint.Port(rawValue: cfg.port) else { return .disconnected(reason: "端口无效") }
        let params = NWParameters.tcp
        if cfg.requiresWiFi { params.requiredInterfaceType = .wifi }
        let conn = NWConnection(host: NWEndpoint.Host(cfg.host), port: port, using: params)
        let queue = DispatchQueue(label: "navi.tcp.\(cfg.host)")

        let lastData = LockedBox(ContinuousClock.now)
        let ready = LockedBox(false)

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<TransportEvent?, Never>) in
                let finished = LockedBox(false)
                @Sendable func finish(_ ev: TransportEvent?) {
                    let first = finished.with { f -> Bool in if f { return false }; f = true; return true }
                    guard first else { return }
                    conn.cancel()
                    done.resume(returning: ev)
                }
                conn.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        ready.with { $0 = true }
                        lastData.with { $0 = .now }
                        cont.yield(.connected)
                        receiveLoop(conn, cont, lastData, finish)
                    case .failed(let err):
                        finish(map(err))
                    case .waiting(let err):
                        // 本地网络权限被拒会停在 waiting 并带特定错误
                        if case .dns(let code) = err, code == -65570 { finish(.localNetworkDenied) }
                    case .cancelled:
                        finish(nil)
                    default: break
                    }
                }
                conn.start(queue: queue)
                // 连接超时 + 静默看门狗
                Task {
                    let started = ContinuousClock.now
                    var silentReportedAt: Double = 0
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(250))
                        if finished.with({ $0 }) { return }
                        if !ready.with({ $0 }) {
                            if started.duration(to: .now) > .seconds(cfg.connectTimeout) { finish(.disconnected(reason: "连接超时")); return }
                        } else {
                            let quiet = lastData.with { $0.duration(to: .now) }.inSeconds
                            if quiet >= cfg.silenceTimeout, quiet - silentReportedAt >= cfg.silenceTimeout {
                                silentReportedAt = quiet
                                cont.yield(.silent(seconds: quiet))
                            }
                            if quiet < cfg.silenceTimeout { silentReportedAt = 0 }
                        }
                    }
                    finish(nil)
                }
            }
        } onCancel: { conn.cancel() }
    }

    private static func receiveLoop(_ conn: NWConnection, _ cont: AsyncStream<TransportEvent>.Continuation,
                                    _ lastData: LockedBox<ContinuousClock.Instant>,
                                    _ finish: @escaping @Sendable (TransportEvent?) -> Void) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                lastData.with { $0 = .now }
                cont.yield(.data([UInt8](data)))
            }
            if let error { finish(map(error)); return }
            if isComplete { finish(.disconnected(reason: "对端关闭连接（设备可能只允许一个客户端）")); return }
            receiveLoop(conn, cont, lastData, finish)
        }
    }

    private static func map(_ err: NWError) -> TransportEvent {
        if case .dns(let code) = err, code == -65570 { return .localNetworkDenied }
        return .disconnected(reason: "\(err)")
    }
}

extension Duration {
    public var inSeconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
