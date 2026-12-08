import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum TransportKind: String, Sendable, Codable { case tcp, udp }

/// 设备默认连接参数。均为据公开资料的事实性互操作数据，**待实测**；你自己的设备以到手实测为准。
public struct DevicePreset: Sendable, Equatable, Identifiable {
    public var id: String { "\(name)|\(transport.rawValue)|\(host ?? "")|\(port)" }
    public let name: String
    public let transport: TransportKind
    public let host: String?        // UDP 监听时为 nil
    public let port: UInt16
    public let note: String
    public init(name: String, transport: TransportKind, host: String?, port: UInt16, note: String) {
        self.name = name; self.transport = transport; self.host = host; self.port = port; self.note = note
    }
}

public enum DevicePresets {
    public static let all: [DevicePreset] = [
        .init(name: "KSNTEK KSN11-W 系 / PilotsTech AW2016", transport: .tcp, host: "192.168.1.1", port: 8888, note: "新版固件默认 8888"),
        .init(name: "KSNTEK / PilotsTech 旧固件", transport: .tcp, host: "192.168.1.1", port: 60000, note: "旧版固件端口"),
        .init(name: "KSNTEK ROT 型", transport: .tcp, host: "192.168.2.1", port: 8888, note: "待实测"),
        .init(name: "CENKIN COE / COE+ / CP3 / GlobPilot", transport: .tcp, host: "192.168.1.1", port: 2000, note: "主流 2000 端口"),
        .init(name: "CENKIN CP4 / CP6", transport: .tcp, host: "10.10.100.254", port: 8899, note: "USR Wi-Fi 模组常见"),
        .init(name: "AD Navigation ADQ-2 / ADX", transport: .tcp, host: "10.33.3.3", port: 8023, note: "主通道"),
        .init(name: "AD Navigation ADQ 备选", transport: .tcp, host: "10.33.3.4", port: 8023, note: "备选 IP"),
        .init(name: "AD Navigation UDP", transport: .udp, host: nil, port: 8000, note: "UDP 数据流"),
        .init(name: "TRENZ Pilot Plug / PPU", transport: .tcp, host: "10.10.10.100", port: 8919, note: "主设备"),
        .init(name: "TRENZ PPU 备选", transport: .tcp, host: "10.10.10.120", port: 8937, note: "扩展端口"),
        .init(name: "Trelleborg SafePilot / ACP NPPU", transport: .udp, host: nil, port: 17608, note: "UDP NPPU"),
        .init(name: "Navicom Dynamics / Navigandi", transport: .tcp, host: "192.168.4.1", port: 5, note: "Wi-Fi AP"),
        .init(name: "Yacht Devices YDWN-02", transport: .tcp, host: "192.168.4.1", port: 1456, note: "NMEA Wi-Fi 网关"),
        .init(name: "Vesper XB-8000", transport: .tcp, host: "192.168.15.1", port: 39150, note: "Vesper 默认"),
        .init(name: "MiniPlex-2Wi / 3Wi", transport: .tcp, host: "10.0.0.1", port: 10110, note: "ShipModul 默认"),
        .init(name: "Trimble Marine PPU", transport: .tcp, host: "10.10.10.22", port: 5018, note: "GNSS/HDT 输出"),
        .init(name: "MOXA NPort / 通用串口服务器", transport: .tcp, host: "192.168.127.254", port: 4001, note: "串口转以太网"),
        .init(name: "通用 NMEA TCP (192.168.1.1:10110)", transport: .tcp, host: "192.168.1.1", port: 10110, note: "标准 10110"),
        .init(name: "通用 NMEA TCP (10.10.100.254:2000)", transport: .tcp, host: "10.10.100.254", port: 2000, note: "USR 2000"),
        .init(name: "Digital Yacht iAIS", transport: .udp, host: nil, port: 2000, note: "UDP 单播"),
        .init(name: "通用 UDP (10110)", transport: .udp, host: nil, port: 10110, note: "UDP 单播"),
        .init(name: "通用 UDP (8888)", transport: .udp, host: nil, port: 8888, note: "UDP 单播"),
    ]

    /// 按当前 WiFi 的 IPv4 地址推荐预设：目标主机与本机在同一 /24 的排前面。
    public static func recommended(forLocalIPv4 ip: String?) -> [DevicePreset] {
        guard let ip, let prefix = prefix24(ip) else { return all }
        let near = all.filter { $0.host.flatMap(prefix24) == prefix }
        return near + all.filter { p in !near.contains(p) }
    }

    public static func prefix24(_ ip: String) -> String? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { return nil }
        return parts.prefix(3).joined(separator: ".")
    }

    /// 读取本机当前 Wi-Fi（en0）私网 IPv4 地址，供子网记忆与插头快速嗅探。
    public static func localWiFiIPv4() -> String? {
        #if canImport(Darwin)
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cur {
            let addr = ptr.pointee
            if let sa = addr.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: addr.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let res = getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST)
                    if res == 0 {
                        let bytes = hostBuf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                        let ip = String(decoding: bytes, as: UTF8.self)
                        if isPrivateIPv4(ip) { return ip }
                    }
                }
            }
            cur = addr.ifa_next
        }
        #endif
        return nil
    }

    /// 是否私网地址（10/8、172.16/12、192.168/16）。用于决定 TCP 是否强制走 WiFi 接口。
    public static func isPrivateIPv4(_ ip: String) -> Bool {
        let p = ip.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
        return p[0] == 10 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168)
    }

    public static func isLoopback(_ ip: String) -> Bool { ip == "127.0.0.1" || ip == "::1" || ip == "localhost" }
}
