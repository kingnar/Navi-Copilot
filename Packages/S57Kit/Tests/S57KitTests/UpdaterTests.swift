import Testing
import Foundation
@testable import S57Kit

/// 真实 NOAA 更新（2026-12-08 下载，见 docs/testdata/README.md）：样例不入库，缺失则跳过。
@Suite struct UpdaterRealDataTests {
    /// (图幅, 更新后期望的 UPDN, 要素数净增量)。净增量 = 各更新文件 FRID 插入数 − 删除数（用独立脚本从原始字节统计）。
    static let sets: [(name: String, updates: [String], delta: Int)] = [
        ("US4CA2BK", ["001"], 125), ("US4CA2CK", ["001", "002"], 12),
        ("US5OAKFF", ["001", "002", "003"], 6), ("US5OAKFG", ["001", "002"], 4), ("US5OAKFH", ["001"], 0),
    ]
    /// 更新后输出摘要（仅防回归：由本实现首次输出录制；语义正确性靠净增量、无悬空引用、环全闭合与基础图幅黄金基线交叉验证）。
    static let updatedDigest: [String: String] = [
        "US4CA2BK": "976a306435ab86961844fb92881dd091372b7ec21637dd0a453c5fb395fb93e3",
        "US4CA2CK": "9d6deaecd91ea8fb696af9e3140fdc9307a0189eb2cc7c36adf9fa5773c3a000",
        "US5OAKFF": "f58920df27430aff62a9eed1a878d45d5b20eb319af98879650be44948dc8bbb",
        "US5OAKFG": "222046f3df07ba55b8070bedc24772d1d228556106e8e1b4a8da38eff69c94b4",
        "US5OAKFH": "b3e87437798ffcc4a83c00079bd3c837d94468a163263dd4dda55dfcc597031a",
    ]

    @Test(arguments: sets.map(\.name))
    func appliesRealUpdates(_ n: String) throws {
        let s = Self.sets.first { $0.name == n }!
        guard let base = RealChartISO8211Tests.load(n + ".000") else { return }
        let cat = try Catalogue.bundled()
        var cell = try S57Cell(data: base)
        let before = try S57Dataset(cell: cell, catalogue: cat)
        for u in s.updates {
            guard let d = RealChartISO8211Tests.load("\(n).\(u)") else { return }
            try cell.apply(update: d)
        }
        #expect(cell.updateNumber == s.updates.count)
        #expect(cell.danglingCount() == 0)
        let after = try S57Dataset(cell: cell, catalogue: cat)
        #expect(after.features.count - before.features.count == s.delta)
        #expect(after.incompleteRings == 0 && after.skippedFeatures == 0)
        #expect(after.metadata.update == String(s.updates.count))
        // 便捷入口与逐个应用结果一致
        let ups = s.updates.compactMap { RealChartISO8211Tests.load("\(n).\($0)") }
        let viaInit = try S57Dataset(base: base, updates: ups, catalogue: cat)
        #expect(Golden.digest(viaInit) == Golden.digest(after))
        #expect(Golden.digest(after) != Golden.digest(before), "更新应改变输出")
        #expect(Golden.digest(after) == Self.updatedDigest[n], "\(n) 更新后输出与录制基线不一致")
    }

    @Test func emptyEdition0UpdateIsRejectedAtomically() throws {
        // NOAA 的 US5CA16M.001：402 字节、EDTN=0（与基础图幅 EDTN=46 不符）→ 按 Fail-Closed 拒绝，图幅保持原状。
        guard let base = RealChartISO8211Tests.load("US5CA16M.000"), let u = RealChartISO8211Tests.load("US5CA16M.001") else { return }
        var cell = try S57Cell(data: base)
        let digestBefore = Golden.digest(try S57Dataset(cell: cell, catalogue: try Catalogue.bundled()))
        #expect(throws: S57UpdateError.editionMismatch(base: "46", update: "0")) { try cell.apply(update: u) }
        #expect(cell.updateNumber == 0)
        #expect(Golden.digest(try S57Dataset(cell: cell, catalogue: try Catalogue.bundled())) == digestBefore)
    }

    @Test func applyAllStopsAtFirstFailure() throws {
        guard let base = RealChartISO8211Tests.load("US4CA2CK.000"), let u1 = RealChartISO8211Tests.load("US4CA2CK.001"),
              let u2 = RealChartISO8211Tests.load("US4CA2CK.002") else { return }
        // 正常序列
        var ok = try S57Cell(data: base)
        let r1 = ok.applyAll([("US4CA2CK.001", u1), ("US4CA2CK.002", u2)])
        #expect(r1.applied == ["US4CA2CK.001", "US4CA2CK.002"] && r1.failed == nil && r1.unapplied.isEmpty)
        #expect(ok.updateNumber == 2)
        // .001 重复：第二份失败，.002 被跳过，图幅停在 UPDN=1
        var bad = try S57Cell(data: base)
        let r2 = bad.applyAll([("a.001", u1), ("b.001", u1), ("c.002", u2)])
        #expect(r2.applied == ["a.001"])
        #expect(r2.failed == .init(name: "b.001", error: .sequenceGap(expected: 2, got: 1)))
        #expect(r2.skipped == ["c.002"] && r2.unapplied == ["b.001", "c.002"])
        #expect(bad.updateNumber == 1)
    }

    @Test func rejectsGapDuplicateAndWrongCell() throws {
        guard let base = RealChartISO8211Tests.load("US4CA2CK.000"), let u1 = RealChartISO8211Tests.load("US4CA2CK.001"),
              let u2 = RealChartISO8211Tests.load("US4CA2CK.002"), let other = RealChartISO8211Tests.load("US4CA2BK.001") else { return }
        var cell = try S57Cell(data: base)
        #expect(throws: S57UpdateError.sequenceGap(expected: 1, got: 2)) { try cell.apply(update: u2) }     // 跳号
        try cell.apply(update: u1)
        #expect(throws: S57UpdateError.sequenceGap(expected: 2, got: 1)) { try cell.apply(update: u1) }     // 重复导入
        #expect(throws: S57UpdateError.cellMismatch(base: "US4CA2CK.000", update: "US4CA2BK.001")) { try cell.apply(update: other) }
        #expect(cell.updateNumber == 1)
        try cell.apply(update: u2)
        #expect(cell.updateNumber == 2)
    }
}

/// 指针 / 属性操作的纯逻辑单测（不依赖样例）。
@Suite struct UpdaterOpsTests {
    typealias C = S57Cell
    @Test func insertDeleteModify() throws {
        var l = [1, 2, 3]
        try C.applyOps(&l, ctl: PtrCtl(ui: 1, ix: 2, n: 2), items: [8, 9], what: "t")       // 在索引 2 处插入，首个新项落在 2
        #expect(l == [1, 8, 9, 2, 3])
        try C.applyOps(&l, ctl: PtrCtl(ui: 1, ix: 6, n: 1), items: [7], what: "t")          // 末尾追加
        #expect(l == [1, 8, 9, 2, 3, 7])
        try C.applyOps(&l, ctl: PtrCtl(ui: 3, ix: 2, n: 2), items: [4, 5], what: "t")       // 修改
        #expect(l == [1, 4, 5, 2, 3, 7])
        try C.applyOps(&l, ctl: PtrCtl(ui: 2, ix: 3, n: 2), items: [], what: "t")           // 删除
        #expect(l == [1, 4, 3, 7])
    }
    @Test func badOpsAreRejected() {
        var l = [1, 2, 3]
        #expect(throws: S57UpdateError.self) { try C.applyOps(&l, ctl: PtrCtl(ui: 1, ix: 5, n: 1), items: [1], what: "t") }   // 插入越界
        #expect(throws: S57UpdateError.self) { try C.applyOps(&l, ctl: PtrCtl(ui: 2, ix: 3, n: 2), items: [], what: "t") }    // 删除越界
        #expect(throws: S57UpdateError.self) { try C.applyOps(&l, ctl: PtrCtl(ui: 3, ix: 1, n: 2), items: [1], what: "t") }   // 项数不符
        #expect(throws: S57UpdateError.self) { try C.applyOps(&l, ctl: PtrCtl(ui: 1, ix: 0, n: 1), items: [1], what: "t") }   // 索引 0
        #expect(throws: S57UpdateError.self) { try C.applyOps(&l, ctl: PtrCtl(ui: 9, ix: 1, n: 1), items: [1], what: "t") }   // 未知指令
        #expect(throws: S57UpdateError.self) { try C.applyOps(&l, ctl: nil, items: [1], what: "t") }                          // 有项无控制
        #expect(l == [1, 2, 3], "失败的操作不得改动列表")
    }
    @Test func attributeMergeAndDelete() {
        var cur = [AttrRow(code: 1, raw: [0x31]), AttrRow(code: 2, raw: [0x32])]
        C.mergeAttrs(&cur, [AttrRow(code: 2, raw: [0x7F]), AttrRow(code: 3, raw: [0x33]), AttrRow(code: 1, raw: [0x39])])
        #expect(cur == [AttrRow(code: 1, raw: [0x39]), AttrRow(code: 3, raw: [0x33])])    // 2 被删、1 被替换、3 追加
    }
}
