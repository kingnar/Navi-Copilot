import Foundation
import Observation
import NaviCore

struct RawLine: Identifiable, Equatable {
    let id: Int
    let text: String
    let valid: Bool
}

enum LinkState: Equatable {
    case idle, connecting, connected, silent(Int), disconnected(String), localNetworkDenied
}

/// 数据源连接与监视的 UI 模型。数据全部在主线程上整理，对界面只暴露 2 Hz 节流后的快照。
@MainActor
@Observable
final class ConnectionModel {
    var host = "192.168.1.1"
    var port = "8888"
    var link: LinkState = .idle
    var rawLines: [RawLine] = []
    var okCount = 0
    var badCount = 0
    var snapshot = OwnShipSnapshot()
    var recording = false
    var recordingPath: String?
    var demoRunning = false

    private let maxRaw = 300
    private var nextID = 0
    private var framer = LineFramer()
    private var assembler = AISAssembler()
    private var fusion = OwnShipFusion()
    private var streamTask: Task<Void, Never>?
    private var uiTask: Task<Void, Never>?
    private var demoServer: EmitterServer?
    private var recordHandle: FileHandle?
    private let clockStart = ContinuousClock.now
    private var sourceName = "plug"

    private var now: Double { clockStart.duration(to: .now).inSeconds }

    func applyPreset(_ p: DevicePreset) {
        host = p.host ?? host
        port = String(p.port)
        sourceName = p.name
    }

    func connect() {
        guard let p = UInt16(port), !host.isEmpty else { link = .disconnected("地址或端口无效"); return }
        start(TCPSourceConfig(host: host, port: p))
    }

    func startDemo() {
        Task {
            do {
                let server = try EmitterServer(scenario: .berthing, timeScale: 1)
                try await server.start()
                demoServer = server
                demoRunning = true
                sourceName = "演示船"
                start(TCPSourceConfig(host: "127.0.0.1", port: server.port))
            } catch { link = .disconnected("演示船启动失败：\(error.localizedDescription)") }
        }
    }

    func disconnect() {
        streamTask?.cancel(); streamTask = nil
        uiTask?.cancel(); uiTask = nil
        demoServer?.stop(); demoServer = nil; demoRunning = false
        stopRecording()
        link = .idle
    }

    func clear() { rawLines.removeAll(); okCount = 0; badCount = 0 }

    // MARK: 记录

    func startRecording() {
        let dir = URL.applicationSupportDirectory.appending(path: "NaviCopilot/recordings", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "")
        let url = dir.appending(path: "\(stamp).nmealog")
        FileManager.default.createFile(atPath: url.path, contents: Data("# NaviCopilot 记录：单调秒\\tUTC\\t来源\\t原始语句\n".utf8))
        recordHandle = try? FileHandle(forWritingTo: url)
        _ = try? recordHandle?.seekToEnd()
        recording = recordHandle != nil
        recordingPath = recording ? url.lastPathComponent : nil
    }

    func stopRecording() {
        try? recordHandle?.close(); recordHandle = nil; recording = false
    }

    // MARK: 内部

    private func start(_ cfg: TCPSourceConfig) {
        streamTask?.cancel(); uiTask?.cancel()
        framer = LineFramer(); assembler = AISAssembler(); fusion = OwnShipFusion()
        let events = TCPSource.events(cfg)
        streamTask = Task { [weak self] in
            for await ev in events {
                guard let self, !Task.isCancelled else { return }
                self.handle(ev)
            }
        }
        uiTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                self.snapshot = self.fusion.snapshot(at: self.now)
            }
        }
    }

    private func handle(_ ev: TransportEvent) {
        switch ev {
        case .connecting: link = .connecting
        case .connected: link = .connected
        case .silent(let s): link = .silent(Int(s))
        case .disconnected(let r): link = .disconnected(r)
        case .localNetworkDenied: link = .localNetworkDenied
        case .data(let bytes):
            if case .silent = link { link = .connected }
            for line in framer.feed(bytes) { ingest(line) }
        }
    }

    private func ingest(_ line: String) {
        let t = now
        var valid = false
        switch NMEA.parse(line) {
        case .success(let s):
            valid = true
            if let d = NMEAStandardDecoder.decode(s) { fusion.ingest(d, source: sourceName, at: t) }
            else if let pkt = assembler.accept(s), pkt.isOwnShip,
                    let bits = AISBits(payload: pkt.payload, fillBits: pkt.fillBits),
                    case .position(let p)? = AISDecoder.decode(bits) { fusion.ingest(ownAIS: p, source: "VDO", at: t) }
        case .failure: break
        }
        if valid { okCount += 1 } else { badCount += 1 }
        rawLines.append(RawLine(id: nextID, text: line, valid: valid)); nextID += 1
        if rawLines.count > maxRaw { rawLines.removeFirst(rawLines.count - maxRaw) }
        if let h = recordHandle {
            let rec = RecordLine(monotonic: t, utc: ISO8601DateFormatter().string(from: .now), source: sourceName, raw: line)
            try? h.write(contentsOf: Data((rec.encoded() + "\n").utf8))
        }
    }
}
