import Foundation
import Network
#if canImport(Darwin)
import Darwin
#endif

/// 嗅探到的引航插头能力标签（用于多源排序与界面展示）。
public enum PlugCapability: String, Sendable, Hashable, CaseIterable {
    case aisVDO = "AIS本船"
    case aisVDM = "AIS目标"
    case gnss = "GNSS"
    case heading = "艏向"
    case rot = "ROT"
    case depth = "测深"
    case wind = "风速"
}

public struct DiscoveredPlug: Sendable, Equatable, Identifiable {
    public var id: String { "\(transport.rawValue):\(host ?? "*"):\(port)" }
    public var transport: TransportKind
    public var host: String?
    public var port: UInt16
    public var name: String
    public var capabilities: Set<PlugCapability>
    public var sampleCount: Int

    public init(transport: TransportKind, host: String?, port: UInt16, name: String, capabilities: Set<PlugCapability>, sampleCount: Int) {
        self.transport = transport; self.host = host; self.port = port; self.name = name
        self.capabilities = capabilities; self.sampleCount = sampleCount
    }

    /// 优先级评分：含 VDO 本船报文最优先，其次含艏向/ROT，再其次 GNSS。
    public var score: Int {
        var s = sampleCount
        if capabilities.contains(.aisVDO) { s += 1000 }
        if capabilities.contains(.heading) { s += 200 }
        if capabilities.contains(.rot) { s += 150 }
        if capabilities.contains(.gnss) { s += 100 }
        if capabilities.contains(.aisVDM) { s += 50 }
        return s
    }
}

/// 局域网引航插头 / PPU 并发嗅探器。
public enum PlugAutoScanner {
    public struct EndpointCandidate: Sendable, Hashable {
        public var transport: TransportKind
        public var host: String?
        public var port: UInt16
        public var label: String
    }

    /// 从一组已通过 NMEA 校验的语句提取设备能力标签。
    public static func classify(sentences: [NMEASentence]) -> Set<PlugCapability> {
        var out: Set<PlugCapability> = []
        for s in sentences {
            if s.start == "!" {
                if s.type == "VDO" { out.insert(.aisVDO) }
                else if s.type == "VDM" { out.insert(.aisVDM) }
                continue
            }
            guard !s.isProprietary else { continue }
            switch s.type {
            case "GGA", "GNS", "RMC", "GLL", "VTG": out.insert(.gnss)
            case "HDT", "THS", "HDG", "HDM": out.insert(.heading)
            case "ROT": out.insert(.rot)
            case "DPT", "DBT": out.insert(.depth)
            case "MWV", "MWD": out.insert(.wind)
            default: break
            }
        }
        return out
    }

    /// 构造去重且按命中概率排序的探测候选列表（同子网记忆端点 → 同子网预设 → 当前 `/24` 常见网关端口 → 其余预设 + UDP）。
    public static func candidateEndpoints(localIPv4: String?,
                                          remembered: (transport: TransportKind, host: String?, port: UInt16)? = nil,
                                          includeSubnetGateways: Bool = true) -> [EndpointCandidate] {
        var seen = Set<String>()
        var out: [EndpointCandidate] = []
        func add(_ t: TransportKind, _ h: String?, _ p: UInt16, _ label: String) {
            let key = "\(t.rawValue)|\(h ?? "*")|\(p)"
            if seen.insert(key).inserted {
                out.append(EndpointCandidate(transport: t, host: h, port: p, label: label))
            }
        }

        if let rem = remembered {
            add(rem.transport, rem.host, rem.port, "上次成功连接")
        }

        let orderedPresets = DevicePresets.recommended(forLocalIPv4: localIPv4)
        let localPrefix = localIPv4.flatMap(DevicePresets.prefix24)

        for p in orderedPresets where p.transport == .tcp && p.host.flatMap(DevicePresets.prefix24) == localPrefix {
            add(.tcp, p.host, p.port, p.name)
        }

        if includeSubnetGateways, let prefix = localPrefix {
            let gatewayHosts = ["\(prefix).1", "\(prefix).254", "\(prefix).100"]
            let commonPorts: [UInt16] = [8888, 2000, 60000, 8899, 10110, 8023, 8919, 39150, 1456, 4001, 5]
            for h in gatewayHosts where h != localIPv4 {
                for port in commonPorts {
                    add(.tcp, h, port, "局域网 \(h):\(port)")
                }
            }
        }

        for p in orderedPresets {
            add(p.transport, p.host, p.port, p.name)
        }
        for udpPort: UInt16 in [2000, 10110, 17608, 8000, 8888] {
            add(.udp, nil, udpPort, "UDP :\(udpPort)")
        }
        return out
    }

    /// 并发探测所有候选端点；收到 `>= 2` 条有效校验 NMEA/AIS 语句即认定为可用插头。
    public static func scan(localIPv4: String?,
                            remembered: (transport: TransportKind, host: String?, port: UInt16)? = nil,
                            extraTCPHosts: [EndpointCandidate] = [],
                            timeoutSeconds: Double = 2.2) async -> [DiscoveredPlug] {
        var candidates = candidateEndpoints(localIPv4: localIPv4, remembered: remembered)
        let existingKeys = Set(candidates.map { "\($0.transport.rawValue)|\($0.host ?? "*")|\($0.port)" })
        for e in extraTCPHosts where !existingKeys.contains("\(e.transport.rawValue)|\(e.host ?? "*")|\(e.port)") {
            candidates.append(e)
        }

        return await withTaskGroup(of: DiscoveredPlug?.self) { group in
            for c in candidates {
                group.addTask {
                    switch c.transport {
                    case .tcp:
                        guard let host = c.host else { return nil }
                        return await probeTCP(host: host, port: c.port, label: c.label, timeoutSeconds: timeoutSeconds)
                    case .udp:
                        return await probeUDP(port: c.port, label: c.label, timeoutSeconds: min(timeoutSeconds, 1.6))
                    }
                }
            }
            var found: [DiscoveredPlug] = []
            for await res in group {
                if let res { found.append(res) }
            }
            return found.sorted { $0.score > $1.score }
        }
    }

    private static func probeTCP(host: String, port: UInt16, label: String, timeoutSeconds: Double) async -> DiscoveredPlug? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let params = NWParameters.tcp
        if DevicePresets.isPrivateIPv4(host) && !DevicePresets.isLoopback(host) {
            params.requiredInterfaceType = .wifi
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        let queue = DispatchQueue(label: "navi.scan.tcp.\(host).\(port)")

        return await withCheckedContinuation { cont in
            let done = LockedBox(false)
            let framer = LockedBox(LineFramer())
            let validSentences = LockedBox<[NMEASentence]>([])

            @Sendable func finish() {
                let first = done.with { f -> Bool in if f { return false }; f = true; return true }
                guard first else { return }
                conn.cancel()
                let list = validSentences.with { $0 }
                guard list.count >= 2 else { cont.resume(returning: nil); return }
                cont.resume(returning: DiscoveredPlug(
                    transport: .tcp, host: host, port: port, name: label,
                    capabilities: classify(sentences: list), sampleCount: list.count
                ))
            }

            @Sendable func readNext() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 2048) { data, _, isComplete, err in
                    if let data, !data.isEmpty {
                        let lines = framer.with { $0.feed([UInt8](data)) }
                        let count = validSentences.with { arr -> Int in
                            for line in lines {
                                if case .success(let s) = NMEA.parse(line) { arr.append(s) }
                            }
                            return arr.count
                        }
                        if count >= 4 { finish(); return }
                    }
                    if isComplete || err != nil { finish(); return }
                    readNext()
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: readNext()
                case .failed, .cancelled: finish()
                default: break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) { finish() }
        }
    }

    private static func probeUDP(port: UInt16, label: String, timeoutSeconds: Double) async -> DiscoveredPlug? {
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &on, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { close(fd); return nil }

        var framer = LineFramer()
        var valid: [NMEASentence] = []
        let deadline = ContinuousClock.now + .seconds(timeoutSeconds)
        var buf = [UInt8](repeating: 0, count: 2048)
        while ContinuousClock.now < deadline && !Task.isCancelled && valid.count < 4 {
            let n = recv(fd, &buf, buf.count, 0)
            if n > 0 {
                for line in framer.feed(Array(buf[0..<n])) {
                    if case .success(let s) = NMEA.parse(line) { valid.append(s) }
                }
            } else {
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        close(fd)
        guard valid.count >= 2 else { return nil }
        return DiscoveredPlug(transport: .udp, host: nil, port: port, name: label,
                              capabilities: classify(sentences: valid), sampleCount: valid.count)
        #else
        return nil
        #endif
    }
}
