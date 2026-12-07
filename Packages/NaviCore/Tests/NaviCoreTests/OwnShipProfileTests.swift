import Testing
import Foundation
@testable import NaviCore

@Suite("本船尺寸 / 吃水有效值解析")
struct OwnShipProfileTests {
    private let manual = ShipDimensions(toBow: 120, toStern: 70, toPort: 16, toStarboard: 16)
    private func st(_ bow: Double = 200, _ stern: Double = 50, _ port: Double = 15, _ stbd: Double = 17, draught: Double? = 10.5, mmsi: Int = 1) -> OwnStatic {
        OwnStatic(mmsi: mmsi, name: "X", dims: ShipDimensions(toBow: bow, toStern: stern, toPort: port, toStarboard: stbd),
                  draughtMetres: draught, updatedAt: 0)
    }
    private func r(_ mode: ProfileMode = .auto, live: OwnStatic? = nil, cached: OwnStatic? = nil, set: Bool = true) -> OwnShipProfile.Resolved {
        OwnShipProfile.resolve(mode: mode, live: live, cached: cached, manualDims: manual, manualDraught: 9, manualSet: set)
    }

    @Test("自动模式：本次 AIS 优先")
    func autoLive() {
        let x = r(live: st(), cached: st(100, 50))
        #expect(x.dims.toBow == 200 && x.dimsSource == .ais)
        #expect(x.draught == 10.5 && x.draughtSource == .ais)
    }
    @Test("自动模式：无本次报告 → 缓存 → 手填 → 默认")
    func fallbackChain() {
        #expect(r(cached: st(100, 50)).dimsSource == .cached)
        #expect(r().dimsSource == .manual && r().dims == manual && r().draught == 9)
        #expect(r(set: false).dimsSource == .default)
    }
    @Test("手动模式：忽略 AIS，且不被覆盖")
    func manualMode() {
        let x = r(.manual, live: st())
        #expect(x.dims == manual && x.dimsSource == .manual && x.draught == 9)
    }
    @Test("可疑尺寸 / 吃水不采用并给出说明")
    func suspicious() {
        let bad = r(live: st(3, 1, 100, 100, draught: 80))
        #expect(bad.dims == manual && bad.dimsSource == .manual)
        #expect(bad.draught == 9 && bad.draughtSource == .manual)
        #expect(bad.issues.count >= 2)
        #expect(!OwnShipProfile.sanity(dims: ShipDimensions(toBow: 10, toStern: 10, toPort: 30, toStarboard: 30), draught: nil).isEmpty)  // 宽 > 长
    }
    @Test("吃水缺（0 = 未录入）：尺寸取 AIS，吃水回退手填")
    func noDraught() {
        let x = r(live: st(draught: nil))
        #expect(x.dimsSource == .ais && x.draughtSource == .manual && x.draught == 9)
    }
    @Test("OwnStatic 可编解码（缓存用）")
    func codable() throws {
        let d = try JSONEncoder().encode(st())
        #expect(try JSONDecoder().decode(OwnStatic.self, from: d) == st())
    }
}
