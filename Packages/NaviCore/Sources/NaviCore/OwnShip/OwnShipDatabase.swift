import Foundation

/// 单艘实船在本地持久化档案库中的记录（按 MMSI 索引）。
/// 自动收到的 AIS 静态与引航员标定的 PPU 天线偏移、核对后吃水各自独立保存，互不覆盖。
public struct VesselRecord: Sendable, Equatable, Codable, Identifiable {
    public var id: Int { mmsi }
    public var mmsi: Int { aisStatic.mmsi }
    public var aisStatic: OwnStatic
    /// 引航员在该船上标定或手填过的 PPU GNSS 天线相对四边距离（独立于船载 AIS 天线）。
    public var customPPUOffset: ShipDimensions?
    /// 该船当航次核对后的手填吃水覆写（可选）。
    public var manualDraughtOverride: Double?
    public var lastSeenUnix: Double

    public init(aisStatic: OwnStatic, customPPUOffset: ShipDimensions? = nil,
                manualDraughtOverride: Double? = nil, lastSeenUnix: Double) {
        self.aisStatic = aisStatic
        self.customPPUOffset = customPPUOffset
        self.manualDraughtOverride = manualDraughtOverride
        self.lastSeenUnix = lastSeenUnix
    }
}

/// 本地多船档案库：按 MMSI 秒级恢复已知船舶尺寸与天线参数，消除 6 分钟 Type 5 等待盲窗。
public struct OwnShipDatabase: Sendable, Codable {
    public var records: [Int: VesselRecord]

    public init(records: [Int: VesselRecord] = [:]) {
        self.records = records
    }

    public func record(for mmsi: Int?) -> VesselRecord? {
        guard let mmsi else { return nil }
        return records[mmsi]
    }

    public mutating func upsertAIS(_ incoming: OwnStatic, unixNow: Double) {
        if var existing = records[incoming.mmsi] {
            var merged = existing.aisStatic
            merged.name = incoming.name ?? merged.name
            merged.callsign = incoming.callsign ?? merged.callsign
            merged.imo = incoming.imo ?? merged.imo
            merged.shipType = incoming.shipType ?? merged.shipType
            merged.dims = incoming.dims ?? merged.dims
            merged.draughtMetres = incoming.draughtMetres ?? merged.draughtMetres
            merged.destination = incoming.destination ?? merged.destination
            merged.updatedAt = incoming.updatedAt
            existing.aisStatic = merged
            existing.lastSeenUnix = unixNow
            records[incoming.mmsi] = existing
        } else {
            records[incoming.mmsi] = VesselRecord(aisStatic: incoming, lastSeenUnix: unixNow)
        }
    }

    public mutating func setPPUOffset(_ dims: ShipDimensions?, for mmsi: Int) {
        if var existing = records[mmsi] {
            existing.customPPUOffset = dims
            records[mmsi] = existing
        } else {
            records[mmsi] = VesselRecord(aisStatic: OwnStatic(mmsi: mmsi, updatedAt: 0), customPPUOffset: dims, lastSeenUnix: 0)
        }
    }

    public mutating func setManualDraught(_ draught: Double?, for mmsi: Int) {
        if var existing = records[mmsi] {
            existing.manualDraughtOverride = draught
            records[mmsi] = existing
        } else {
            records[mmsi] = VesselRecord(aisStatic: OwnStatic(mmsi: mmsi, updatedAt: 0), manualDraughtOverride: draught, lastSeenUnix: 0)
        }
    }

    public func encodeJSON() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(self)
    }

    public static func decodeJSON(_ data: Data) throws -> OwnShipDatabase {
        try JSONDecoder().decode(OwnShipDatabase.self, from: data)
    }
}

/// 双天线体轴位移实时估计器：
/// 当 PPU GNSS 位置与船载 AIS VDO 位置同时在线且船体运动平稳时，
/// 通过投影 `(pos_gnss - pos_ais)` 至船体坐标系，推算 PPU 天线相对船体四边的实际距离。
public struct DualAntennaEstimator: Sendable {
    public struct Estimate: Sendable, Equatable {
        /// PPU 相对船载 AIS 天线的前向偏移（正 = 更靠船首，米）。
        public var deltaForwardMeters: Double
        /// PPU 相对船载 AIS 天线的右舷偏移（正 = 更靠右舷，米）。
        public var deltaStarboardMeters: Double
        /// 两根天线之间的水平总距离（米）。
        public var horizontalDistanceMeters: Double
        /// 推算得到的 PPU 天线四向距离（已限制在船体包围盒内）。
        public var estimatedPPUDims: ShipDimensions
        public var sampleCount: Int
    }

    private struct Sample: Sendable {
        var forward: Double
        var starboard: Double
    }

    private var samples: [Sample] = []
    private let maxSamples = 15

    public init() {}

    public mutating func reset() { samples.removeAll() }

    public mutating func add(gnss: Position, ais: Position, headingDeg: Double,
                             aisDims: ShipDimensions, sogKnots: Double?, rotDegPerMin: Double?) -> Estimate? {
        if let s = sogKnots, s > 12 { return estimate(aisDims: aisDims) }
        if let r = rotDegPerMin, abs(r) > 3 { return estimate(aisDims: aisDims) }

        let rad = Double.pi / 180
        let earthR = 6_371_000.0
        let dLat = (gnss.latitude - ais.latitude) * rad * earthR
        let dLon = (gnss.longitude - ais.longitude) * rad * earthR * cos(ais.latitude * rad)
        let psi = headingDeg * rad
        // 船体前向单位向量 = (sin ψ, cos ψ)，右舷单位向量 = (cos ψ, -sin ψ)
        let forward = dLon * sin(psi) + dLat * cos(psi)
        let starboard = dLon * cos(psi) - dLat * sin(psi)
        let dist = (forward * forward + starboard * starboard).squareRoot()
        guard dist <= max(aisDims.length, 400) else { return estimate(aisDims: aisDims) }

        samples.append(Sample(forward: forward, starboard: starboard))
        if samples.count > maxSamples { samples.removeFirst(samples.count - maxSamples) }
        return estimate(aisDims: aisDims)
    }

    public func estimate(aisDims: ShipDimensions) -> Estimate? {
        guard samples.count >= 5 else { return nil }
        let fwd = samples.map(\.forward).sorted()[samples.count / 2]
        let stbd = samples.map(\.starboard).sorted()[samples.count / 2]
        let dist = (fwd * fwd + stbd * stbd).squareRoot()

        let rawBow = aisDims.toBow - fwd
        let rawPort = aisDims.toPort + stbd
        guard rawBow >= -2, rawBow <= aisDims.length + 2,
              rawPort >= -2, rawPort <= aisDims.beam + 2 else { return nil }

        let clampedBow = min(aisDims.length, max(0, rawBow))
        let clampedPort = min(aisDims.beam, max(0, rawPort))
        let ppuDims = ShipDimensions(
            toBow: clampedBow,
            toStern: max(0, aisDims.length - clampedBow),
            toPort: clampedPort,
            toStarboard: max(0, aisDims.beam - clampedPort)
        )
        return Estimate(
            deltaForwardMeters: fwd,
            deltaStarboardMeters: stbd,
            horizontalDistanceMeters: dist,
            estimatedPPUDims: ppuDims,
            sampleCount: samples.count
        )
    }
}
