import Foundation

/// 一条已组包完成的 AIS 封装语句。
public struct AISPacket: Equatable, Sendable {
    public let isOwnShip: Bool      // VDO
    public let channel: String
    public let payload: String
    public let fillBits: Int
}

/// VDM / VDO 多片组包。乱序、缺片、序号冲突的残片被丢弃并计数。
public struct AISAssembler: Sendable {
    private struct Pending { var total: Int; var next: Int; var payload: String; var channel: String; var own: Bool; var at: Double }
    private var pending: [String: Pending] = [:]
    public private(set) var discarded = 0

    public init() {}

    /// 残片存活秒数与上限（审核 N-45）。
    static let pendingTTL = 10.0, maxPending = 32, maxFragments = 5

    public mutating func accept(_ s: NMEASentence, at now: Double = ProcessInfo.processInfo.systemUptime) -> AISPacket? {
        pending = pending.filter { now >= $0.value.at && now - $0.value.at <= Self.pendingTTL }
        guard s.start == "!", s.talker.count == 2, s.type == "VDM" || s.type == "VDO",
              s.fields.count >= 6,
              let total = Int(s.fields[0]), let num = Int(s.fields[1]), total >= 1, total <= Self.maxFragments, (1...total).contains(num),
              let fill = Int(s.fields[5]) else { discarded += 1; return nil }
        let own = s.type == "VDO"
        let channel = s.fields[3]
        let key = "\(s.talker)\(s.type)|\(s.fields[2])|\(channel)"
        let payload = s.fields[4]
        if total == 1 {
            return AISPacket(isOwnShip: own, channel: channel, payload: payload, fillBits: fill)
        }
        if num == 1 {
            if pending[key] != nil { discarded += 1 }
            if pending.count >= Self.maxPending, let oldest = pending.min(by: { $0.value.at < $1.value.at })?.key {
                pending.removeValue(forKey: oldest)
                discarded += 1
            }
            pending[key] = Pending(total: total, next: 2, payload: payload, channel: channel, own: own, at: now)
            return nil
        }
        guard var p = pending[key], p.total == total, p.next == num else {
            pending[key] = nil
            discarded += 1
            return nil
        }
        p.payload += payload
        if num == total {
            pending[key] = nil
            return AISPacket(isOwnShip: p.own, channel: p.channel, payload: p.payload, fillBits: fill)
        }
        p.next += 1
        pending[key] = p
        return nil
    }
}
