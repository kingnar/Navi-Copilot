import Foundation

/// 点状水下危险物的 S-52 表达判定（OBSTRN04 / WRECKS02 的点分支 + UDWHAZ 孤立危险物），
/// 逻辑转述自 OpenCPN `s52cnsy.cpp`（GPL，仅转述，见 SPEC §8）。安全等深线由船员随时调整，
/// 因此本类型只做**与安全等深线无关**的部分（缺省深度、静态符号、候选标记），最后一步比较留给渲染层的图层谓词：
/// 候选孤立危险物 = `iso == 1`；在渲染时 `dv <= 安全等深线 且 hostD1 >= 安全等深线` 才画 ISODGR51。
public enum S57Hazard {
    public struct Result: Equatable, Sendable {
        /// 非孤立危险物时使用的符号。
        public let symbol: String?
        /// 仅沉船：`VALSOU` 小于安全等深线时改用的符号（DANGER51；否则用 `symbol` = DANGER52），渲染层按安全等深线二选一。
        public let shallowSymbol: String?
        /// UDWHAZ 比较用的深度：有 `VALSOU` 取之，否则按 CATOBS / WATLEV / CATWRK 取缺省（−15 表示按危险处理）。
        public let depthValue: Double?
        /// 可能是孤立危险物：EXPSOU ≠ 1 且不是干出（WATLEV 1/2）。仍须所在水深面 `DRVAL1 ≥ 安全等深线` 才成立。
        public let isolatedCandidate: Bool
    }

    public static func double(_ a: S57Attr?) -> Double? {
        switch a { case .double(let d)?: return d; case .int(let i)?: return Double(i); default: return nil }
    }
    public static func int(_ a: S57Attr?) -> Int? {
        switch a { case .int(let i)?: return i; case .double(let d)?: return Int(d); case .list(let l)?: return l.first; default: return nil }
    }

    /// `CS(OBSTRN04)` / `CS(WRECKS02)` 的点分支。其他物标或条件符号过程返回 nil。
    public static func evaluate(acronym: String, csp: String, attrs: [String: S57Attr]) -> Result? {
        let valsou = double(attrs["VALSOU"])
        let watlev = int(attrs["WATLEV"]), expsou = int(attrs["EXPSOU"])
        let isWreck = csp == "WRECKS02"
        guard csp == "OBSTRN04" || isWreck else { return nil }

        // 比较用深度
        var dv: Double?
        if let v = valsou { dv = v }
        else if isWreck {
            if let cw = int(attrs["CATWRK"]), [1, 2, 4, 5].contains(cw) { dv = cw == 1 ? 20 : cw == 2 ? 0 : -15 }
            else { switch watlev { case nil: dv = -15; case 3?: dv = 0.01; case 5?: dv = 0; case 1?, 2?, 4?, 6?: dv = -15; default: break } }
        } else if expsou != 1 {
            if int(attrs["CATOBS"]) == 6 { dv = 0.01 }
            else { switch watlev { case nil, 0?: dv = -15; case 5?: dv = 0; case 3?: dv = 0.01; default: dv = -15 } }
        }
        let candidate = expsou != 1 && watlev != 1 && watlev != 2 && dv != nil

        // 静态符号
        var sym: String?, shallow: String?
        if isWreck {
            if valsou != nil { sym = "DANGER52"; shallow = "DANGER51" }
            else {
                let cw = int(attrs["CATWRK"])
                if let cw, let w = watlev {
                    if cw == 1, w == 3 { sym = "WRECKS04" }
                    else if cw == 2, w == 3 { sym = "WRECKS05" }
                    else if cw == 4 || cw == 5 || [1, 2, 4, 5].contains(w) { sym = "WRECKS01" }
                    else { sym = "WRECKS05" }
                }
            }
        } else if let v = valsou {
            if v > 20 { sym = "DANGER52" }
            else if acronym == "UWTROC" { sym = (watlev == nil || watlev == 3 || ![4, 5].contains(watlev!)) ? "DANGER51" : "UWTROC04" }
            else {
                switch watlev {
                case nil: sym = "DANGER01"
                case 1?, 2?: sym = "LNDARE01"
                case 3?: sym = "DANGER52"
                case 4?, 5?: sym = "DANGER53"
                default: sym = "DANGER51"
                }
            }
        } else if acronym == "UWTROC" {
            switch watlev { case 2?: sym = "LNDARE01"; case 3?: sym = "UWTROC03"; default: sym = "UWTROC04" }
        } else {
            switch watlev { case nil, 3?: sym = "OBSTRN01"; case 1?, 2?: sym = "OBSTRN11"; case 4?, 5?: sym = "OBSTRN03"; default: sym = "OBSTRN01" }
        }
        return Result(symbol: sym, shallowSymbol: shallow, depthValue: dv, isolatedCandidate: candidate)
    }

    /// 线 / 面分支的表达（OBSTRN04 / WRECKS02，转述自 OpenCPN `s52cnsy.cpp`）。与点分支一样，孤立危险物的最后比较留给渲染层。
    public struct ShapeResult: Equatable, Sendable {
        public let line: (pattern: String, width: Int, colour: String)?   // LS：SOLD / DASH / DOTT
        public let areaColour: String?                                    // AC
        public let areaPattern: String?                                   // AP
        public let lowAccuracyLine: String?                               // LC（QUAPOS 2..9 时替换 LS）
        public let valueLabel: Double?                                    // 在线中点 / 面中心写的水深值（SNDFRM02）
        public let depthValue: Double?                                    // UDWHAZ 比较用深度
        public let isolatedCandidate: Bool
        public static func == (a: Self, b: Self) -> Bool {
            a.line?.pattern == b.line?.pattern && a.line?.width == b.line?.width && a.line?.colour == b.line?.colour
                && a.areaColour == b.areaColour && a.areaPattern == b.areaPattern && a.lowAccuracyLine == b.lowAccuracyLine
                && a.valueLabel == b.valueLabel && a.depthValue == b.depthValue && a.isolatedCandidate == b.isolatedCandidate
        }
    }

    /// `CS(OBSTRN04)` / `CS(WRECKS02)` 的线、面分支。`isArea` 区分面与线。面要素无 VALSOU 时 OpenCPN 还会调 `_DEPVAL01` 取下方水深面的最小深度，
    /// 这里未实现（按属性取缺省深度）【待核实：与 OpenCPN 在无 VALSOU 的面障碍物上可能不同】。
    public static func evaluateShape(csp: String, attrs: [String: S57Attr], isArea: Bool) -> ShapeResult? {
        let isWreck = csp == "WRECKS02"
        guard csp == "OBSTRN04" || isWreck else { return nil }
        let valsou = double(attrs["VALSOU"])
        let watlev = int(attrs["WATLEV"]), catobs = int(attrs["CATOBS"])
        let quapos = int(attrs["QUAPOS"])
        let lowAcc = quapos.map { (2..<10).contains($0) } ?? false
        // UDWHAZ 比较深度与候选：沿用点分支（evaluate 对 UWTROC 等的差异只在符号，深度规则相同）
        let pt = evaluate(acronym: isWreck ? "WRECKS" : "OBSTRN", csp: csp, attrs: attrs)
        let dv = pt?.depthValue, cand = pt?.isolatedCandidate ?? false
        func ls(_ p: String, _ c: String) -> (String, Int, String) { (p, 2, c) }

        if isWreck {
            var line: (String, Int, String)?, ac: String?
            if lowAcc { /* LC 替换线型 */ }
            else if let v = valsou { line = v <= 20 ? ls("DOTT", "CHBLK") : ls("DASH", "CHBLK") }
            else {
                switch watlev {
                case 1?, 2?: line = ls("SOLD", "CSTLN")
                case 4?: line = ls("DASH", "CSTLN")
                default: line = ls("DOTT", "CSTLN")
                }
            }
            if valsou == nil, isArea {
                switch watlev { case 1?, 2?: ac = "CHBRN"; case 4?: ac = "DEPIT"; default: ac = "DEPVS" }
            }
            return ShapeResult(line: line, areaColour: ac, areaPattern: nil, lowAccuracyLine: lowAcc ? "LOWACC41" : nil,
                               valueLabel: (valsou ?? 99) <= 20 ? valsou : nil, depthValue: dv, isolatedCandidate: cand)
        }
        if !isArea {
            if lowAcc { return ShapeResult(line: nil, areaColour: nil, areaPattern: nil, lowAccuracyLine: "LOWACC31", valueLabel: nil, depthValue: dv, isolatedCandidate: cand) }
            let l = (valsou ?? 0) > 20 ? ls("DASH", "CHBLK") : ls("DOTT", "CHBLK")
            return ShapeResult(line: l, areaColour: nil, areaPattern: nil, lowAccuracyLine: nil,
                               valueLabel: (valsou ?? 99) <= 20 ? valsou : nil, depthValue: dv, isolatedCandidate: cand)
        }
        // OBSTRN04 面
        if let v = valsou {
            return ShapeResult(line: v <= 20 ? ls("DOTT", "CHBLK") : ls("DASH", "CHBLK"), areaColour: nil, areaPattern: nil, lowAccuracyLine: nil,
                               valueLabel: v, depthValue: dv, isolatedCandidate: cand)
        }
        switch watlev {
        case 1?, 2?: return ShapeResult(line: ls("SOLD", "CSTLN"), areaColour: "CHBRN", areaPattern: nil, lowAccuracyLine: nil, valueLabel: nil, depthValue: dv, isolatedCandidate: cand)
        case 4?: return ShapeResult(line: ls("DASH", "CSTLN"), areaColour: "DEPIT", areaPattern: nil, lowAccuracyLine: nil, valueLabel: nil, depthValue: dv, isolatedCandidate: cand)
        case 3?, 5?:
            return ShapeResult(line: ls("DOTT", "CHBLK"), areaColour: "DEPVS", areaPattern: catobs == 6 ? "FOULAR01" : nil, lowAccuracyLine: nil, valueLabel: nil, depthValue: dv, isolatedCandidate: cand)
        default:
            return ShapeResult(line: ls("DOTT", "CHBLK"), areaColour: "DEPVS", areaPattern: nil, lowAccuracyLine: nil, valueLabel: nil, depthValue: dv, isolatedCandidate: cand)
        }
    }

    /// 点落在哪些深度面（DEPARE / DRGARE）里；取其中最大的 DRVAL1（缺失按 −1 记，DEPARE 缺值即干出）。点不在任何面内返回 nil。
    /// `areas`：每个面的外包框与各环（含内环，奇偶规则判点）。
    public struct DepthArea: Sendable {
        let rings: [[Coord]]
        let drval1: Double
        let box: (w: Double, s: Double, e: Double, n: Double)
        public init?(feature f: S57Feature) {
            guard f.acronym == "DEPARE" || f.acronym == "DRGARE", case .polygon(let rs)? = f.geometry, !rs.isEmpty else { return nil }
            rings = rs
            drval1 = S57Hazard.double(f.attrs["DRVAL1"]) ?? -1
            let all = rs.flatMap { $0 }
            box = (all.map(\.lon).min() ?? 0, all.map(\.lat).min() ?? 0, all.map(\.lon).max() ?? 0, all.map(\.lat).max() ?? 0)
        }
        func contains(_ p: Coord) -> Bool {
            guard p.lon >= box.w, p.lon <= box.e, p.lat >= box.s, p.lat <= box.n else { return false }
            var inside = false
            for r in rings where S57GeoJSON.contains(r, p) { inside.toggle() }
            return inside
        }
    }

    public static func hostDepth(at p: Coord, in areas: [DepthArea]) -> Double? {
        var best: Double?
        for a in areas where a.contains(p) { best = max(best ?? -.infinity, a.drval1) }
        return best
    }
}
