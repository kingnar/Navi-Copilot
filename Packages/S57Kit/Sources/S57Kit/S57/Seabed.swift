import Foundation

/// 底质文字（SBDARE 的 NATSUR / NATQUA）：把属性列表译成海图缩写。
/// 属性码值取自 S-57（OpenCPN `s57expectedinput.csv` 的 113 / 114 项，已核对）；**缩写本身是按 IHO INT 1 的惯用写法凭记忆写的，
/// 未对照 INT 1 原文核实【待核实】**，且多项组合的连接方式（此处用逗号，限定词前缀）也未核实。
public enum S57Seabed {
    static let nature: [Int: String] = [1: "M", 2: "Cy", 3: "Si", 4: "S", 5: "St", 6: "G", 7: "P", 8: "Cb", 9: "R", 11: "Lv", 14: "Co", 17: "Sh", 18: "Bo"]
    static let quality: [Int: String] = [1: "f", 2: "m", 3: "c", 4: "bk", 5: "sy", 6: "so", 7: "sf", 8: "v", 9: "ca", 10: "h"]

    static func ints(_ a: S57Attr?) -> [Int] {
        switch a { case .list(let l)?: return l; case .int(let i)?: return [i]; case .double(let d)?: return [Int(d)]; default: return [] }
    }

    /// 无 NATSUR 返回 nil。限定词数量与底质数量一致时逐项配对（如 "fS,cG"）；否则全部限定词缀在第一项前。
    public static func label(_ attrs: [String: S57Attr]) -> String? {
        let nat = ints(attrs["NATSUR"]), qua = ints(attrs["NATQUA"])
        let mats = nat.compactMap { nature[$0] }
        guard !mats.isEmpty else { return nil }
        let quals = qua.compactMap { quality[$0] }
        if quals.count == nat.count, nat.count == mats.count { return zip(quals, mats).map { $0 + $1 }.joined(separator: ",") }
        var out = mats
        out[0] = quals.joined() + out[0]
        return out.joined(separator: ",")
    }
}
