import Foundation

public enum TransportKind: String, Sendable, Codable { case tcp, udp }

/// 设备默认连接参数。均为据公开资料的事实性互操作数据，**待实测**；你自己的设备以到手实测为准。
public struct DevicePreset: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let transport: TransportKind
    public let host: String?        // UDP 监听时为 nil
    public let port: UInt16
    public let note: String
}

public enum DevicePresets {
    public static let all: [DevicePreset] = [
        .init(name: "KSNTEK KSN11-W 系 / PilotsTech AW2016", transport: .tcp, host: "192.168.1.1", port: 8888, note: "旧固件为 60000；待实测"),
        .init(name: "KSNTEK ROT 型", transport: .tcp, host: "192.168.2.1", port: 8888, note: "待实测"),
        .init(name: "CENKIN COE / COE+ / CP3 / GlobPilot", transport: .tcp, host: "192.168.1.1", port: 2000, note: "待实测"),
        .init(name: "CENKIN CP4 / CP6", transport: .tcp, host: "10.10.100.254", port: 8899, note: "待实测"),
        .init(name: "Vesper XB-8000", transport: .tcp, host: "192.168.15.1", port: 39150, note: "待实测"),
        .init(name: "MiniPlex-2Wi", transport: .tcp, host: "10.0.0.1", port: 10110, note: "待实测"),
        .init(name: "Digital Yacht iAIS", transport: .udp, host: nil, port: 2000, note: "UDP 单播，待实测"),
        .init(name: "通用 UDP", transport: .udp, host: nil, port: 10110, note: "UDP 单播"),
    ]

    /// 按当前 WiFi 的 IPv4 地址推荐预设：目标主机与本机在同一 /24 的排前面。
    public static func recommended(forLocalIPv4 ip: String?) -> [DevicePreset] {
        guard let ip, let prefix = prefix24(ip) else { return all }
        let near = all.filter { $0.host.flatMap(prefix24) == prefix }
        return near + all.filter { p in !near.contains(p) }
    }

    static func prefix24(_ ip: String) -> String? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { return nil }
        return parts.prefix(3).joined(separator: ".")
    }

    /// 是否私网地址（10/8、172.16/12、192.168/16）。用于决定 TCP 是否强制走 WiFi 接口。
    public static func isPrivateIPv4(_ ip: String) -> Bool {
        let p = ip.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
        return p[0] == 10 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168)
    }

    public static func isLoopback(_ ip: String) -> Bool { ip == "127.0.0.1" || ip == "::1" || ip == "localhost" }
}
