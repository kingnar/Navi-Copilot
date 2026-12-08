import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// UDP 单播接收（组播授权在重签包里拿不到，v1 不承诺）。BSD socket + DispatchSourceRead，SO_REUSEADDR/SO_REUSEPORT。
public enum UDPSource {
    public struct Config: Sendable {
        public var port: UInt16
        /// 无包提示阈值；超过则上报 `.silent`，建议改用 TCP。
        public var silenceTimeout: Double = 10
        public init(port: UInt16) { self.port = port }
    }

    public static func events(_ cfg: Config) -> AsyncStream<TransportEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(TransportBuffer.limit)) { cont in
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { cont.yield(.disconnected(reason: "socket 创建失败 errno=\(errno)")); cont.finish(); return }
            let flags = fcntl(fd, F_GETFL, 0)
            if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &on, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = cfg.port.bigEndian
            addr.sin_addr.s_addr = INADDR_ANY.bigEndian
            let bound = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            guard bound == 0 else {
                let e = errno; close(fd)
                cont.yield(.disconnected(reason: "绑定 UDP \(cfg.port) 失败 errno=\(e)")); cont.finish(); return
            }
            let queue = DispatchQueue(label: "navi.udp.\(cfg.port)")
            let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            let last = LockedBox(ContinuousClock.now)
            src.setEventHandler {
                var buf = [UInt8](repeating: 0, count: 2048)
                while true {
                    let n = recv(fd, &buf, buf.count, 0)
                    if n > 0 {
                        last.with { $0 = .now }
                        cont.yield(.data(Array(buf[0..<n])))
                    } else {
                        break
                    }
                }
            }
            src.setCancelHandler { close(fd) }
            src.resume()
            cont.yield(.connected)
            let watchdog = Task {
                var reported = false
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    let quiet = last.with { $0.duration(to: .now) }.inSeconds
                    if quiet >= cfg.silenceTimeout { if !reported { cont.yield(.silent(seconds: quiet)); reported = true } } else { reported = false }
                }
            }
            cont.onTermination = { _ in watchdog.cancel(); src.cancel() }
        }
    }
}
