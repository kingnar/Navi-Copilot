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
    /// 建连 `.ready` 后立即下发的字节荷载（如 `$ECAIQ,SSD*2C\r\n`）；只读或回放场景留空。
    public var onReadyPayloads: [Data] = []
    public init(host: String, port: UInt16) { self.host = host; self.port = port }

    /// 私网地址强制走 WiFi 接口（避开蜂窝与 VPN 接管）；回环（模拟器验收）与公网不加约束。
    public var requiresWiFi: Bool { DevicePresets.isPrivateIPv4(host) && !DevicePresets.isLoopback(host) }
}

public enum TCPSource {
    /// 返回事件流：连接、数据、静默、断开；断开后按指数退避自动重连，直到流被取消。
    /// 可选 `outbound` 用于在连接期间按需向设备写入标准查询语句（如 3 s 补发静态查询）。
    public static func events(_ cfg: TCPSourceConfig, outbound: AsyncStream<Data>? = nil) -> AsyncStream<TransportEvent> {
        // 有界缓冲（审核 C-12）：消费者卡顿时丢最旧数据块而不是无限涨内存；LineFramer 会在下一个 $ / ! 处重新同步
        AsyncStream(bufferingPolicy: .bufferingNewest(TransportBuffer.limit)) { cont in
            let activeConn = LockedBox<NWConnection?>(nil)
            let pendingOutbound = LockedBox<[Data]>([])
            let outTask = outbound.map { stream in
                Task {
                    for await payload in stream {
                        if Task.isCancelled { break }
                        if let c = activeConn.with({ $0 }) {
                            c.send(content: payload, completion: .contentProcessed { _ in })
                        } else {
                            pendingOutbound.with { q in
                                if q.count < 16 { q.append(payload) }
                            }
                        }
                    }
                }
            }
            let task = Task {
                var backoff = cfg.backoffInitial
                while !Task.isCancelled {
                    cont.yield(.connecting)
                    let (reason, didConnect) = await runOnce(cfg, cont, activeConn: activeConn, pendingOutbound: pendingOutbound)
                    activeConn.with { $0 = nil }
                    if didConnect { backoff = cfg.backoffInitial }
                    if Task.isCancelled { break }
                    if let reason { cont.yield(reason) }
                    try? await Task.sleep(for: .seconds(backoff))
                    backoff = min(cfg.backoffMax, backoff * 2)
                }
                outTask?.cancel()
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel(); outTask?.cancel() }
        }
    }

    /// 一次连接生命周期；返回要上报的断开事件及是否曾成功建连。
    private static func runOnce(_ cfg: TCPSourceConfig,
                                _ cont: AsyncStream<TransportEvent>.Continuation,
                                activeConn: LockedBox<NWConnection?>,
                                pendingOutbound: LockedBox<[Data]>) async -> (TransportEvent?, Bool) {
        guard let port = NWEndpoint.Port(rawValue: cfg.port) else { return (.disconnected(reason: "端口无效"), false) }
        let params = NWParameters.tcp
        if cfg.requiresWiFi { params.requiredInterfaceType = .wifi }
        let conn = NWConnection(host: NWEndpoint.Host(cfg.host), port: port, using: params)
        let queue = DispatchQueue(label: "navi.tcp.\(cfg.host)")

        let lastData = LockedBox(ContinuousClock.now)
        let ready = LockedBox(false)
        let everReady = LockedBox(false)

        let ev = await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<TransportEvent?, Never>) in
                let finished = LockedBox(false)
                @Sendable func finish(_ ev: TransportEvent?) {
                    let first = finished.with { f -> Bool in if f { return false }; f = true; return true }
                    guard first else { return }
                    activeConn.with { if $0 === conn { $0 = nil } }
                    conn.cancel()
                    done.resume(returning: ev)
                }
                conn.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        ready.with { $0 = true }
                        everReady.with { $0 = true }
                        lastData.with { $0 = .now }
                        activeConn.with { $0 = conn }
                        let queued = pendingOutbound.with { let q = $0; $0.removeAll(); return q }
                        for payload in (cfg.onReadyPayloads + queued) where !payload.isEmpty {
                            conn.send(content: payload, completion: .contentProcessed { _ in })
                        }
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
        return (ev, everReady.with { $0 })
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
