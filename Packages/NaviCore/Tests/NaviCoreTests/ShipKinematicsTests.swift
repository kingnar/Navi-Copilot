import XCTest
@testable import NaviCore

final class ShipKinematicsTests: XCTestCase {
    /// 0.01 s 小步积分对照：恒 (u_P, v_P, r) 在船体系下，用 ENU 速度逐步累加。
    private func integrate(_ k: ShipKinematics, x: Double, y: Double, horizon: Double, dt: Double = 0.01) -> Vec2 {
        var e = 0.0, n = 0.0, psi = k.psi
        let p = k.bodyVelocity(x: x, y: y)
        for _ in 0..<Int((horizon / dt).rounded()) {          // 用整数步数，避免浮点累加多走一步
            let w = ShipKinematics.enu(u: p.u, v: p.v, psi: psi + k.r * dt / 2)   // 中点法
            e += w.e * dt; n += w.n * dt
            psi += k.r * dt
        }
        return Vec2(e, n)
    }

    func testClosedFormMatchesNumericIntegration() {
        // 12 kn、COG 与艏向差 8°、右转 6°/min，6 分钟
        let k = ShipKinematics(sogKnots: 12, cogDeg: 48, headingDeg: 40, rotDegPerMin: 6)
        for (x, y) in [(0.0, 0.0), (150, 0), (-50, 16), (75, -16)] {
            let a = k.displacement(ofBody: x, y: y, after: 360)
            let b = integrate(k, x: x, y: y, horizon: 360)
            XCTAssertLessThan((a - b).length, 0.05, "点 (\(x), \(y)) 闭式与数值积分相差应小于 5 cm")
        }
    }

    func testStraightWhenNoRotation() {
        let k = ShipKinematics(sogKnots: 10, cogDeg: 90, headingDeg: 90, rotDegPerMin: nil)
        let d = k.displacement(after: 60)
        XCTAssertEqual(d.e, 10 * Units.mpsPerKnot * 60, accuracy: 1e-6)
        XCTAssertEqual(d.n, 0, accuracy: 1e-6)
    }

    func testContinuousAsRotationVanishes() {
        let tiny = ShipKinematics(u: 3, v: 0.4, r: 2e-9, psi: 0.7)      // 略大于直线阈值
        let zero = ShipKinematics(u: 3, v: 0.4, r: 0, psi: 0.7)
        XCTAssertLessThan((tiny.displacement(after: 600) - zero.displacement(after: 600)).length, 1e-2)
    }

    func testPureSwayAllPointsEqualVelocity() {
        let kn = 0.1 / Units.mpsPerKnot
        let k = ShipKinematics(sogKnots: kn, cogDeg: 90, headingDeg: 0, rotDegPerMin: 0)       // 纯右舷横移
        for x in [150.0, 0, -50] {
            let w = k.velocity(x: x, y: 0)
            XCTAssertEqual(w.e, 0.1, accuracy: 1e-9); XCTAssertEqual(w.n, 0, accuracy: 1e-9)
        }
    }

    func testRotationAboutAntennaBowStarboardSternPort() {
        let k = ShipKinematics(sogKnots: 0, cogDeg: 0, headingDeg: 0, rotDegPerMin: 6)
        let r = 6 * Double.pi / 10800
        XCTAssertEqual(k.bodyVelocity(x: 150, y: 0).v, r * 150, accuracy: 1e-12)
        XCTAssertEqual(k.bodyVelocity(x: -50, y: 0).v, -r * 50, accuracy: 1e-12)
        XCTAssertEqual(k.bodyVelocity(x: 0, y: 16).u, -r * 16, accuracy: 1e-12)     // 右舷点向后
    }

    func testPivotPosition() {
        // 船绕前方 20 m 处转动：天线横向速度 v = −r·20 → pivotX = 20
        let r = 4 * Double.pi / 10800
        let k = ShipKinematics(u: 0.1, v: -r * 20, r: r, psi: 0)
        XCTAssertEqual(k.pivotX!, 20, accuracy: 1e-9)
        // 该点自身横向速度为 0
        XCTAssertEqual(k.bodyVelocity(x: 20, y: 0).v, 0, accuracy: 1e-12)
        // 无转动 → 无支点
        XCTAssertNil(ShipKinematics(u: 1, v: 0.2, r: 0, psi: 0).pivotX)
    }

    func testTrajectoryStartsAtOriginAndEndsAtHorizon() {
        let k = ShipKinematics(sogKnots: 0.5, cogDeg: 10, headingDeg: 0, rotDegPerMin: 4)
        let tr = k.trajectory(ofBody: 150, y: 0, horizon: 100, step: 30)       // 0,30,60,90,100
        XCTAssertEqual(tr.count, 5)
        XCTAssertEqual(tr[0], Vec2(0, 0))
        XCTAssertEqual(tr.last!.e, k.displacement(ofBody: 150, y: 0, after: 100).e, accuracy: 1e-12)
    }

    func testRotatedRigidBodyDistanceConserved() {
        // 刚体：任意时刻船首与船尾距离恒为船长
        let k = ShipKinematics(sogKnots: 1, cogDeg: 20, headingDeg: 10, rotDegPerMin: 30)
        let b0 = k.offset(x: 150, y: 0), s0 = k.offset(x: -50, y: 0)
        for t in [10.0, 60, 120] {
            let b = b0 + k.displacement(ofBody: 150, y: 0, after: t)
            let s = s0 + k.displacement(ofBody: -50, y: 0, after: t)
            XCTAssertEqual((b - s).length, 200, accuracy: 1e-6)
        }
    }

    func testHeadingAfter() {
        let k = ShipKinematics(sogKnots: 0, cogDeg: 0, headingDeg: 350, rotDegPerMin: 6)
        XCTAssertEqual(k.heading(after: 600), 350 + 60, accuracy: 1e-9)
    }
}
