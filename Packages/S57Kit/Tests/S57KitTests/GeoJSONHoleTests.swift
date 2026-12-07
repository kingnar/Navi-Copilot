import Testing
import Foundation
@testable import S57Kit

@Suite("审核回归：多外环内洞归属")
struct GeoJSONHoleTests {
    @Test func holeGoesToContainingOuterRing() throws {
        func sq(_ x: Double, _ y: Double, _ s: Double, ccw: Bool) -> [Coord] {
            let p = [Coord(lon: x, lat: y), Coord(lon: x + s, lat: y), Coord(lon: x + s, lat: y + s), Coord(lon: x, lat: y + s), Coord(lon: x, lat: y)]
            return ccw ? p : p.reversed()
        }
        // 两个外环（逆时针）：A 在 0…10，B 在 20…30；洞在 A 内，但环序里排在 B 之后
        let f = S57Feature(rcid: 1, objl: 42, acronym: "DEPARE", prim: 3,
                           geometry: .polygon([sq(0, 0, 10, ccw: true), sq(20, 0, 10, ccw: true), sq(2, 2, 2, ccw: false)]), attrs: [:])
        let json = try #require(JSONSerialization.jsonObject(with: S57GeoJSON.data([f])) as? [String: Any])
        let feats = try #require(json["features"] as? [[String: Any]])
        let geom = try #require(feats[0]["geometry"] as? [String: Any])
        let polys = try #require(geom["coordinates"] as? [[[[Double]]]])
        #expect(polys.count == 2)
        #expect(polys[0].count == 2)      // A 带洞
        #expect(polys[1].count == 1)      // B 无洞
    }
}
