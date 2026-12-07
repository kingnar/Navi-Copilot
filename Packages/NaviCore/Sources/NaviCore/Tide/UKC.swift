import Foundation

/// 富余水深（UKC）估算。只做确定性的代数扣减，所有项都显式列出；气象增减水 v1 不计（无气压 / 风输入）。
public enum UKC {
    /// Barrass (2004) 浅水下沉量（m）。受限航道分母 50，开阔 100；船速 ≤0.3 kn 视为 0。系数与 weather-briefing 一致。
    public static func squatM(speedKnots: Double, cb: Double = 0.81, confined: Bool = true) -> Double {
        let v = max(0, speedKnots)
        guard v > 0.3 else { return 0 }
        return min(2.5, cb * v * v / (confined ? 50 : 100))
    }

    public struct Input: Sendable {
        /// 海图水深（m，相对海图基准面，即 S-57 的 SDAT）。
        public var chartDepthM: Double
        public var tideHeightM: Double
        public var draftM: Double
        public var squatM: Double
        /// 手动输入的波浪 / 其他裕度。
        public var waveAllowanceM: Double
        /// 潮高拟合 RMSE（m）。预报不确定度，从富余里扣除。
        public var tideRmseM: Double
        /// 水深基准与潮高基准是否已核对一致（人工确认）。
        public var datumConfirmed: Bool
        public init(chartDepthM: Double, tideHeightM: Double, draftM: Double, squatM: Double = 0, waveAllowanceM: Double = 0,
                    tideRmseM: Double = 0, datumConfirmed: Bool) {
            self.chartDepthM = chartDepthM; self.tideHeightM = tideHeightM; self.draftM = draftM; self.squatM = squatM
            self.waveAllowanceM = waveAllowanceM; self.tideRmseM = tideRmseM; self.datumConfirmed = datumConfirmed
        }
    }
    public enum Result: Sendable, Equatable {
        /// 基准未核对：只显示潮高，不给 UKC。
        case datumUnconfirmed
        case clearance(m: Double, ofDraftPercent: Double)
    }

    public static func compute(_ i: Input) -> Result {
        guard i.datumConfirmed else { return .datumUnconfirmed }
        let c = i.chartDepthM + i.tideHeightM - i.draftM - i.squatM - i.waveAllowanceM - i.tideRmseM
        return .clearance(m: c, ofDraftPercent: i.draftM > 0 ? c / i.draftM * 100 : .infinity)
    }
}
