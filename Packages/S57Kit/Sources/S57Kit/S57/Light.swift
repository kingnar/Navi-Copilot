import Foundation

/// `CS(LIGHTS06)` 的灯表达判定（转述自 OpenCPN `s52cnsy.cpp` 的 LIGHTS06 / `_selSYcol`，GPL，仅转述，见 SPEC §8）。
/// 只做与显示尺度无关的部分：选哪个灯符号、是否扇形灯及其颜色 / 起止方位；画多大交给渲染层。
public enum S57Light {
    public enum SectorColour: String, Sendable { case red = "LITRD", green = "LITGN", yellow = "LITYW", magenta = "CHMGD", faint = "CHBLK" }

    public struct Sector: Equatable, Sendable {
        public let colour: SectorColour
        public let faint: Bool          // LITVIS 为 3 / 7 / 8（不可见 / 微弱 / 模糊）：改画细黑弧
        public let startBearing: Double // 自海向灯的方位 +180，即扇形朝海一侧的起点（度，顺时针，0..<360）
        public let sweep: Double        // 张角（度）
        public let arcRadiusMM: Double  // 弧半径（毫米，按 VALNMR 分档），腿线固定 25 mm
    }

    public struct Result: Equatable, Sendable {
        public let symbol: String?      // 非扇形灯或全向灯的符号
        public let rotation: Double?    // 符号旋转（度）；闪光符号固定 135
        public let sector: Sector?
    }

    static func list(_ a: S57Attr?) -> [Int] {
        switch a { case .list(let l)?: return l; case .int(let i)?: return [i]; default: return [] }
    }

    /// 单色 / 双色灯的闪光符号：红 → LIGHTS11，绿 → LIGHTS12，白·黄·橙 → LIGHTS13，其余 LITDEF11；双色仅「白 + 红 / 绿」有定义。
    static func flareSymbol(_ col: [Int]) -> String {
        if col.count == 1 {
            if col[0] == 3 { return "LIGHTS11" }
            if col[0] == 4 { return "LIGHTS12" }
            if [1, 6, 11].contains(col[0]) { return "LIGHTS13" }
        } else if col.count == 2 {
            if col.contains(1), col.contains(3) { return "LIGHTS11" }
            if col.contains(1), col.contains(4) { return "LIGHTS12" }
        }
        return "LITDEF11"
    }

    static func sectorColour(_ col: [Int]) -> SectorColour {
        if col.count == 1 {
            if col[0] == 3 { return .red }
            if col[0] == 4 { return .green }
            if [1, 6, 11].contains(col[0]) { return .yellow }
        } else if col.count == 2 {
            if col.contains(1), col.contains(3) { return .red }
            if col.contains(1), col.contains(4) { return .green }
        }
        return .magenta
    }

    public static func evaluate(attrs: [String: S57Attr]) -> Result {
        let catlit = list(attrs["CATLIT"]), litvis = list(attrs["LITVIS"])
        let valnmr = S57Hazard.double(attrs["VALNMR"]) ?? 9
        // 航空障碍灯 / 雾灯类
        if catlit.contains(8) || catlit.contains(11) { return Result(symbol: "LIGHTS82", rotation: nil, sector: nil) }
        if catlit.contains(9) { return Result(symbol: "LIGHTS81", rotation: nil, sector: nil) }
        var col = list(attrs["COLOUR"])
        if col.isEmpty { col = [12] }   // 无颜色按洋红

        let s1 = S57Hazard.double(attrs["SECTR1"]), s2 = S57Hazard.double(attrs["SECTR2"])
        let flare = Result(symbol: flareSymbol(col), rotation: 135, sector: nil)
        guard let a = s1, let b = s2 else { return flare }       // 非扇形灯（与 IHO 一致，全部用闪光符号；OpenCPN 对 VALNMR ≥ 10 改画圆弧，不取）
        let sweep = a > b ? b - a + 360 : b - a
        if sweep < 1 || sweep == 360 { return flare }              // 全向灯
        let faint = !Set(litvis).isDisjoint(with: [3, 7, 8])
        let start = (a > 180 ? a - 180 : a + 180)
        let radius: Double = valnmr > 0 ? (valnmr < 15 ? 10 : valnmr < 30 ? 15 : 20) : 20
        return Result(symbol: nil, rotation: nil,
                      sector: Sector(colour: faint ? .faint : sectorColour(col), faint: faint, startBearing: start.truncatingRemainder(dividingBy: 360), sweep: sweep, arcRadiusMM: radius))
    }
}
