import Foundation
import Network

/// 本机 TCP 场景发生器：模拟插头 WiFi 透传（GNSS 1 Hz + VDO 约 10 s 一报）。
/// `timeScale` > 1 时墙钟间隔缩短、场景时间同比加快，供测试使用。
public final class EmitterServer: @unchecked Sendable {
    private let listener: NWListener
    private let scenario: Scenario
    private let timeScale: Double
    private let targetCount: Int
    private let queue = DispatchQueue(label: "navi.emitter")
    private let conns = LockedBox<[NWConnection]>([])
    private var task: Task<Void, Never>?

    public var port: UInt16 { listener.port?.rawValue ?? 0 }

    public init(port: UInt16 = 0, scenario: Scenario, timeScale: Double = 1, targetCount: Int = 0) throws {
        self.targetCount = targetCount
        self.scenario = scenario
        self.timeScale = timeScale
        // 演示船只给本机 App 用，不得对同一 Wi-Fi 的其他设备开放（审核 N-22）
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        listener = try NWListener(using: params, on: port == 0 ? .any : NWEndpoint.Port(rawValue: port)!)
    }

    /// 启动并等待监听就绪。
    public func start() async throws {
        let readyFlag = LockedBox(false)
        listener.newConnectionHandler = { [conns, queue] c in
            c.start(queue: queue)
            conns.with { $0.append(c) }
        }
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { st in
                switch st {
                case .ready: if readyFlag.with({ let f = $0; $0 = true; return !f }) { k.resume() }
                case .failed(let e): if readyFlag.with({ let f = $0; $0 = true; return !f }) { k.resume(throwing: e) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        let scale = timeScale, sc = scenario
        let others = SimTargets.make(count: targetCount, around: sc.start)
        task = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self else { return }
                let t = Double(tick)                      // 场景秒
                let truth = sc.truth(at: t)
                var lines = ScenarioSentences.gnss(truth, utcSecondOfDay: 8 * 3600 + tick)
                if tick % 10 == 0 { lines.append(ScenarioSentences.vdo(truth, second: tick)) }
                if tick % 360 == 5 { lines.append(contentsOf: ScenarioSentences.vdoStatic()) }
                // 他船：每艘每 3 个场景秒报一次（轮转），VDM 通道
                for (i, o) in others.enumerated() where (tick + i) % 3 == 0 {
                    lines.append(o.vdm(at: t, second: tick))
                }
                self.broadcast(lines.joined(separator: "\r\n") + "\r\n")
                tick += 1
                try? await Task.sleep(for: .seconds(1 / scale))
            }
        }
    }

    private func broadcast(_ text: String) {
        let data = Data(text.utf8)
        for c in conns.with({ $0 }) { c.send(content: data, completion: .contentProcessed { _ in }) }
    }

    public func stop() {
        task?.cancel()
        listener.cancel()
        conns.with { $0.forEach { $0.cancel() }; $0.removeAll() }
    }
}
