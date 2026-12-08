import Foundation

/// S-52 条件符号过程 RESARE02（限制区）的纯逻辑移植（依据 OpenCPN `s52cnsy.cpp`，GPL，仅个人自用）。
/// 只输出「中心符号名」与「符号化边界线型」；符号画在面中心的 App 端另行处理。
public enum S57Restrict {
    public struct Result: Equatable, Sendable {
        public let symbol: String       // 如 `ENTRES51`
        public let boundary: String     // 复合线型名，如 `RESARE51`
    }

    static func list(_ a: S57Attr?) -> [Int] {
        switch a { case .list(let l)?: return l; case .int(let i)?: return [i]; default: return [] }
    }

    public static func resare02(_ attrs: [String: S57Attr]) -> Result {
        let restrn = list(attrs["RESTRN"]), catrea = list(attrs["CATREA"])
        func any(_ l: [Int], _ s: [Int]) -> Bool { l.contains { s.contains($0) } }
        let catA = [1, 8, 9, 12, 14, 19, 21, 25]            // 不含「有限制」的 CATREA 组（OpenCPN 八进制 \001\010\011\014\016\023\025\031）
        let catB = [4, 5, 6, 7, 10, 18, 20, 22, 23, 24]     // \004\005\006\007\012\022\024\026\027\030
        if !restrn.isEmpty {
            if any(restrn, [7, 8, 14]) {
                let sym: String
                if any(restrn, [1, 2, 3, 4, 5, 6]) { sym = "ENTRES61" }
                else if any(catrea, catA) { sym = "ENTRES61" }
                else if any(restrn, [9, 10, 11, 12, 13]) { sym = "ENTRES71" }
                else if any(catrea, catB) { sym = "ENTRES71" }
                else { sym = "ENTRES51" }
                return Result(symbol: sym, boundary: "RESARE51")
            }
            if any(restrn, [1, 2]) {
                let sym: String
                if any(restrn, [3, 4, 5, 6]) { sym = "ACHRES61" }
                else if any(catrea, catA) { sym = "ACHRES61" }
                else if any(restrn, [9, 10, 11, 12, 13]) { sym = "ACHRES71" }
                else if any(catrea, catB) { sym = "ACHRES71" }
                else { sym = "RESTRN51" }
                return Result(symbol: sym, boundary: "RESARE51")
            }
            if any(restrn, [3, 4, 5, 6]) {
                let sym: String
                if any(catrea, catA) { sym = "FSHRES51" }
                else if any(restrn, [9, 10, 11, 12, 13]) { sym = "FSHRES71" }
                else if any(catrea, catB) { sym = "FSHRES71" }
                else { sym = "FSHRES51" }
                return Result(symbol: sym, boundary: "FSHRES51")
            }
            return Result(symbol: any(restrn, [9, 10, 11, 12, 13]) ? "INFARE51" : "RSRDEF51", boundary: "CTYARE51")
        }
        let sym: String
        if any(catrea, catA) { sym = any(catrea, catB) ? "CTYARE71" : "CTYARE51" }
        else { sym = any(catrea, catB) ? "INFARE51" : "RSRDEF51" }
        return Result(symbol: sym, boundary: "CTYARE51")
    }

    /// RESTRN01 / RESCSP01：只按 RESTRN 选符号（不看 CATREA）；无 RESTRN 返回 nil。
    public static func restrn01(_ attrs: [String: S57Attr]) -> String? {
        let r = list(attrs["RESTRN"])
        guard !r.isEmpty else { return nil }
        func any(_ s: [Int]) -> Bool { r.contains { s.contains($0) } }
        let other = any([9, 10, 11, 12, 13])
        if any([7, 8, 14]) { return any([1, 2, 3, 4, 5, 6]) ? "ENTRES61" : (other ? "ENTRES71" : "ENTRES51") }
        if any([1, 2]) { return any([3, 4, 5, 6]) ? "ACHRES61" : (other ? "ACHRES71" : "ACHRES51") }
        if any([3, 4, 5, 6]) { return other ? "FSHRES71" : "FSHRES51" }
        return other ? "INFARE51" : "RSRDEF51"
    }
}
