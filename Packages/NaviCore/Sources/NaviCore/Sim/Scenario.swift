import Foundation

/// 场景发生器的本船真值。仅用于演示与端到端验证，不参与产品算法。
public struct ShipTruth: Sendable, Equatable {
    public var lat: Double, lon: Double
    public var headingDeg: Double
    public var sogKn: Double
    public var cogDeg: Double
    public var rotDegPerMin: Double
}

public struct Scenario: Sendable {
    public let name: String
    public let start: (lat: Double, lon: Double)
    public let eastMps: Double
    public let northMps: Double
    public let headingStartDeg: Double
    /// (起始秒, 结束秒, °/min) 的转首段。
    public let turns: [(from: Double, to: Double, rate: Double)]

    public func truth(at t: Double) -> ShipTruth {
        var hdg = headingStartDeg
        var rot = 0.0
        for seg in turns {
            let covered = max(0, min(t, seg.to) - seg.from)
            hdg += seg.rate / 60 * covered
            if t >= seg.from && t < seg.to { rot = seg.rate }
        }
        let n = northMps * t, e = eastMps * t
        let lat = start.lat + n / 111_320
        let lon = start.lon + e / (111_320 * cos(start.lat * .pi / 180))
        let speed = (eastMps * eastMps + northMps * northMps).squareRoot()
        var cog = atan2(eastMps, northMps) * 180 / .pi
        if cog < 0 { cog += 360 }
        return ShipTruth(lat: lat, lon: lon, headingDeg: HeadingKalman.wrap(hdg), sogKn: speed * 1.943_844,
                         cogDeg: speed > 0 ? cog : 0, rotDegPerMin: rot)
    }

    /// 靠泊演示：以 0.15 m/s 横向靠拢、0.05 m/s 前进，60–180 s 内以 4°/min 右转。
    public static let berthing = Scenario(name: "berthing", start: (31.2, 121.5), eastMps: 0.15, northMps: 0.05,
                                          headingStartDeg: 0, turns: [(60, 180, 4)])
    /// 稳态直航。
    public static let steady = Scenario(name: "steady", start: (31.2, 121.5), eastMps: 0, northMps: 2.5,
                                        headingStartDeg: 0, turns: [])

    public static func named(_ n: String) -> Scenario? {
        switch n { case "berthing": .berthing; case "steady": .steady; default: nil }
    }
}

/// 把真值编成 NMEA 语句。高频（插头 GNSS）每秒一组；VDO 按调用方节奏。
public enum ScenarioSentences {
    public static func gnss(_ s: ShipTruth, utcSecondOfDay: Int) -> [String] {
        let hh = utcSecondOfDay / 3600 % 24, mm = utcSecondOfDay / 60 % 60, ss = utcSecondOfDay % 60
        let time = String(format: "%02d%02d%02d.00", hh, mm, ss)
        func ddmm(_ v: Double, deg: Int) -> String {
            let a = abs(v); let d = Int(a); let m = (a - Double(d)) * 60
            return String(format: "%0\(deg)d%07.4f", d, m)
        }
        let lat = ddmm(s.lat, deg: 2) + "," + (s.lat >= 0 ? "N" : "S")
        let lon = ddmm(s.lon, deg: 3) + "," + (s.lon >= 0 ? "E" : "W")
        return [
            NMEA.sentence(body: "GPRMC,\(time),A,\(lat),\(lon),\(String(format: "%.2f", s.sogKn)),\(String(format: "%.1f", s.cogDeg)),061226,,,A"),
            NMEA.sentence(body: "GPVTG,\(String(format: "%.1f", s.cogDeg)),T,,M,\(String(format: "%.2f", s.sogKn)),N,0.0,K,A"),
            NMEA.sentence(body: "GPGGA,\(time),\(lat),\(lon),1,10,0.8,3.0,M,0.0,M,,"),
        ]
    }

    /// 演示船 MMSI。App 在实船模式下据此忽略档案库里旧版本遗留的演示船记录（审核 C-02）。
    public static let demoOwnMMSI = 412000001

    /// 本船类型 5（演示数据：200 × 32 m、吃水 10.5 m；天线距首 150 / 尾 50 / 左 16 / 右 16）。
    public static func vdoStatic(mmsi: Int = demoOwnMMSI) -> [String] {
        let p = AISEncoder.staticVoyage(mmsi: mmsi, imo: 9_876_543, callsign: "BDEMO", name: "DEMO VESSEL", shipType: 70,
                                        toBow: 150, toStern: 50, toPort: 16, toStarboard: 16,
                                        draughtDecimetres: 105, destination: "SHANGHAI")
        return AISEncoder.fragments(payload: p.payload, fill: p.fill)
    }

    public static func vdo(_ s: ShipTruth, second: Int, mmsi: Int = demoOwnMMSI) -> String {
        let p = AISEncoder.position(mmsi: mmsi, lat: s.lat, lon: s.lon, sogKn: s.sogKn, cog: s.cogDeg,
                                    heading: Int(s.headingDeg.rounded()) % 360,
                                    rotAIS: AISEncoder.rotAIS(degPerMin: abs(s.rotDegPerMin) < 0.05 ? 0 : s.rotDegPerMin),
                                    second: second % 60)
        return AISEncoder.sentence(payload: p.payload, fill: p.fill)
    }
}
