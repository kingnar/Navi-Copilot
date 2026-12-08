import Foundation

/// 本船轨迹预测：对地速度大小不变、航迹向以 ROT 匀速转动的解析圆弧（不含流；SPEC「预测」一节）。
public enum Prediction {
    /// SPEC：SOG < 0.15 kn 且 |ROT| < 2°/min 时隐藏预测。
    public static func isVisible(sogKnots: Double, rotDegPerMin: Double) -> Bool {
        sogKnots >= 0.15 || abs(rotDegPerMin) >= 2
    }

    /// 从原点出发、各时刻 (E, N) 米偏移；`cogDeg` 为真航迹向，`rotDegPerMin` 右转为正。
    public static func arc(sogKnots: Double, cogDeg: Double, rotDegPerMin: Double,
                           horizon: Double = 360, step: Double = 30) -> [Vec2] {
        let v = sogKnots * Units.mpsPerKnot
        let c0 = cogDeg * .pi / 180
        let w = rotDegPerMin * .pi / 10800                  // rad/s
        // 对地速度大小不变、航迹向以 ROT 匀速转动 = 以航迹向为「艏向」、u = SOG、v = 0 的恒 (u, v, r) 圆弧
        return stride(from: 0.0, through: horizon, by: step).map { t in
            ShipKinematics.displacement(u: v, v: 0, r: w, psi: c0, t: t)
        }
    }
}
