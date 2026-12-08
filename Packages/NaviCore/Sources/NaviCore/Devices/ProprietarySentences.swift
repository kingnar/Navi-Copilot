import Foundation

/// PPU 专有语句状态摘要（仅解码公开资料/设备说明书有明确依据的通用状态字段；未确认字段原样保留在监视页）。
public struct ProprietaryStatus: Sendable, Equatable {
    public var vendor: String
    public var batteryPercent: Double?
    public var rollDeg: Double?
    public var pitchDeg: Double?
    public var rtkQuality: String?
    public var note: String?
}

public enum ProprietaryDecoder {
    /// 尝试从 `$P...` 专有语句提取可确认的健康/电量/姿态字段；无法确认的返回 nil（交由监视页原样显示）。
    public static func decode(_ s: NMEASentence) -> ProprietaryStatus? {
        guard s.isProprietary else { return nil }
        let f = s.fields
        // 1. AD Navigation 心跳/电量语句：$PADN,<id>,BATT,<pct>,... 或 $PADN,<id>,HB,...
        if s.type == "ADN", f.count >= 3 {
            let tag = f[1].uppercased()
            if tag == "BATT", let pct = Double(f[2]), (0...100).contains(pct) {
                return ProprietaryStatus(vendor: "AD Navigation", batteryPercent: pct, note: "电量 \(Int(pct))%")
            }
            if tag == "HB" {
                return ProprietaryStatus(vendor: "AD Navigation", note: "心跳在线")
            }
            return ProprietaryStatus(vendor: "AD Navigation")
        }
        // 2. KSNTEK：$PKSNTEK,...（电量/状态字段随固件变化，确认百分比特征时提取）
        if s.type.hasPrefix("KSNTEK") {
            let pct = f.compactMap { Double($0) }.first { (1...100).contains($0) && $0.rounded() == $0 }
            return ProprietaryStatus(vendor: "KSNTEK", batteryPercent: pct, note: pct.map { "疑似电量 \(Int($0))%（字段含义未经实测，勿作依据）" })
        }
        // 3. CENKIN：$PCOEP / $PCOET（横纵摇与加速度等状态，待实录定标）
        if s.type == "COEP" || s.type == "COET" {
            return ProprietaryStatus(vendor: "CENKIN", note: "终端扩展状态（\(s.type)）")
        }
        return nil
    }
}
