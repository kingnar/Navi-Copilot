import Foundation

/// 演示用他船：围绕起点的确定性伪随机直航船，只用于演示与性能验证。
public struct SimTarget: Sendable {
    public let mmsi: Int
    let lat0: Double, lon0: Double, sogKn: Double, cog: Double

    func position(at t: Double) -> (lat: Double, lon: Double) {
        let mps = sogKn * Units.mpsPerKnot
        let dn = mps * cos(cog * .pi / 180) * t, de = mps * sin(cog * .pi / 180) * t
        let f = LocalFrame(lat0: lat0, lon0: lon0)
        let p = f.toLatLon(Vec2(de, dn))
        return (p.lat, p.lon)
    }

    public func vdm(at t: Double, second: Int) -> String {
        let p = position(at: t)
        let e = AISEncoder.position(mmsi: mmsi, lat: p.lat, lon: p.lon, sogKn: sogKn, cog: cog,
                                    heading: Int(cog.rounded()) % 360, rotAIS: 0, second: second % 60)
        return AISEncoder.sentence(talkerType: "AIVDM", payload: e.payload, fill: e.fill)
    }
}

public enum SimTargets {
    /// 线性同余发生器，保证每次演示一致。
    public static func make(count: Int, around c: (lat: Double, lon: Double)) -> [SimTarget] {
        var s: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) }
        let f = LocalFrame(lat0: c.lat, lon0: c.lon)
        return (0..<count).map { i in
            let r = 400 + next() * 6 * Units.metresPerNauticalMile       // 距本船 0.2–6 nm
            let a = next() * 2 * .pi
            let p = f.toLatLon(Vec2(r * sin(a), r * cos(a)))
            return SimTarget(mmsi: 200_000_000 + i, lat0: p.lat, lon0: p.lon, sogKn: next() < 0.2 ? 0 : next() * 15, cog: next() * 360)
        }
    }
}
