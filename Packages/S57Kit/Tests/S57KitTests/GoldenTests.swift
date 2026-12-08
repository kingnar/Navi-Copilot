import Testing
import Foundation
import CryptoKit
@testable import S57Kit

/// 黄金回归：把 `S57Dataset` 的完整输出（要素、几何、边界、属性、计数）规范化后取 SHA256。
/// P1a 重构（记录层 / 几何组装拆分）前后必须逐项一致；样例不入库，缺失则跳过。
enum Golden {
    static func canonical(_ ds: S57Dataset) -> String {
        var s = ""
        let m = ds.metadata
        s += "META \(m.name)|\(m.edition)|\(m.update)|\(m.issueDate)|\(m.intendedUsage)|\(m.horizontalDatum)|\(m.verticalDatum)|\(m.soundingDatum)|\(m.compilationScale)|\(m.depthUnits)|\(m.coordUnits)|\(m.coordMultiplier)|\(m.soundingMultiplier)|\(m.attrLevel)|\(m.natLevel)|\(m.structure)\n"
        s += "CNT \(m.countMeta) \(m.countCartographic) \(m.countGeo) \(m.countCollection) \(m.countIsolatedNodes) \(m.countConnectedNodes) \(m.countEdges) \(m.countFaces)\n"
        s += "DS \(ds.incompleteRings) \(ds.skippedFeatures) \(ds.features.count)\n"
        func c(_ p: Coord) -> String { "\(p.lon),\(p.lat)" }
        for f in ds.features {
            s += "F \(f.rcid) \(f.objl) \(f.acronym) \(f.prim)\n"
            switch f.geometry {
            case .point(let p)?: s += "P \(c(p))\n"
            case .soundings(let pts)?: s += "S " + pts.map { "\(c($0.0))@\($0.1)" }.joined(separator: ";") + "\n"
            case .lines(let ls)?: for l in ls { s += "L " + l.map(c).joined(separator: ";") + "\n" }
            case .polygon(let rs)?: for r in rs { s += "R " + r.map(c).joined(separator: ";") + "\n" }
            case nil: s += "N\n"
            }
            for b in f.boundary { s += "B " + b.map(c).joined(separator: ";") + "\n" }
            // QUAPOS 来自节点（空间记录）的 ATTV（P3e 新增），不属于基线录制时的输出，单独由 `QuaposTests` 覆盖
            for k in f.attrs.keys.sorted() where k != "QUAPOS" { s += "A \(k)=\(f.attrs[k]!)\n" }
        }
        return s
    }
    static func digest(_ ds: S57Dataset) -> String {
        SHA256.hash(data: Data(canonical(ds).utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

@Suite struct GoldenRegressionTests {
    /// 重构前（P1a 之前的 `S57Dataset`，2026-12-08）录制的基线摘要。
    static let baseline: [String: String] = [
        "US3CA1GF": "6b3282eb6cb9de45f090d017cf80ad1bc93607fb78e0e421691358deb6731b12",
        "US4CA2BK": "449fb724003d23a0389ef029107b41f72e00af74dc494d23d8f27b421e74e840",
        "US4CA2CK": "9de57861ce59e6e37016bb5417a6b6d8aed315498d3dae911085aaf67b5b497c",
        "US5CA16M": "741946a66b48a2d233c8d7dba18dec4325966d162846b3b640ae54f3b9e5c14a",
        "US5OAKEI": "54bd3077c27c828e8d14a6cf46271f4da0b7806a191b18d0dcc01eb567a7a183",
        "US5OAKFF": "3d35fa08481621875660abd8e911dda985a40d98589355dbffc1633bbf691853",
        "US5OAKFG": "a3ddc8cd5ec3f374eeae1728cd353ca498f4a9108ddc25d72846a5d97ca55383",
        "US5OAKFH": "7def58cfc7318a1d4cc0ff927d72fefcd3df0af6b3dd73a8aa41b2b3bba5e8a7",
        "US5MA22M": "5a9591222e680de3fc26346cbf780e90fb0ecdca485238810b81753dcc1fce01",
        "US5MA1AM": "55501ffeabe3d3be252c4de6f5f6b1df3951371c7ac96cfd7731601fba5db107",
        "US5CA13M": "8be5b7314017e1d51196ea04a09c3ab8c53bfbf7ffaf1d183f044ce7e75e6de6",
    ]
    @Test(arguments: baseline.keys.sorted())
    func baseCellUnchanged(_ n: String) throws {
        guard let d = RealChartISO8211Tests.load(n + ".000") else { return }   // 样例不入库，缺失则跳过
        let ds = try S57Dataset(data: d, catalogue: try Catalogue.bundled())
        #expect(Golden.digest(ds) == Self.baseline[n], "\(n).000 输出与重构前基线不一致")
    }
}

@Suite struct QuaposTests {
    /// 空间记录里的 QUAPOS 应并入点要素；其余要素不受影响。真实样例里统计一遍，并要求取值在 S-57 枚举 1…11 内。
    @Test(arguments: GoldenRegressionTests.baseline.keys.sorted())
    func quaposFromNodes(_ n: String) throws {
        guard let d = RealChartISO8211Tests.load(n + ".000") else { return }
        let ds = try S57Dataset(data: d, catalogue: try Catalogue.bundled())
        var withQ = 0
        for f in ds.features {
            guard let q = f.attrs["QUAPOS"] else { continue }
            withQ += 1
            #expect(f.prim == 1, "QUAPOS 只应并入点要素")
            if case .int(let v) = q { #expect((1...11).contains(v)) } else { Issue.record("QUAPOS 类型异常 \(q)") }
        }
        print("\(n): \(withQ) 个点要素带 QUAPOS")
    }
}
