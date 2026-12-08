import Foundation
import NaviCore

/// 一次靠泊评估的全部结果（原先私有于 `BerthGaugeView`）。
struct BerthEval {
    var input: BerthInput?, reason: String?, stsIssue: String?
    var line: BerthLine?, result: BerthResult?
    var endLine: BerthLine?, endResult: BerthResult?
    var centerLine: BerthLine?, centerResult: BerthResult?
    var worst: BerthAlert
}

/// 靠泊评估：仪表显示与告警监视共用同一实现。
@MainActor
enum BerthEvaluator {
    static func evaluate(model: ConnectionModel, store: BerthStore, display: DisplayPrefs?) -> BerthEval {
        let (input, inputReason) = model.berthInput()
        let kpMode = display?.keyPointMode ?? .shoulder15
        // 已绑定 STS 目标时只认 STS 线：目标不可用就明确报原因，不回退到普通泊位线（审核 S1-4）
        func pickLine() -> (line: BerthLine?, stsIssue: String?) {
            if let mmsi = store.stsTargetMMSI {
                guard let inp = input else { return (nil, nil) }
                switch model.stsLine(mmsi: mmsi, ownLat: inp.lat, ownLon: inp.lon) {
                case .line(let l): return (l, nil)
                case .issue(let i): return (nil, i.message)
                }
            }
            return (input.flatMap { store.active(near: $0.lat, lon: $0.lon, headingDeg: $0.headingDeg) }
                    ?? store.active(near: nil, lon: nil), nil)
        }
        let (line, stsIssue) = pickLine()
        let reason = inputReason ?? stsIssue
        let result = (input != nil && line != nil) ? Berthing.evaluate(input!, line: line!, keyPointMode: kpMode) : nil
        let endLine = input.flatMap { store.endLine(near: $0.lat, lon: $0.lon) }
        let endResult = (input != nil && endLine != nil) ? Berthing.evaluate(input!, line: endLine!, keyPointMode: kpMode) : nil
        let centerLine = input.flatMap { store.centerline(near: $0.lat, lon: $0.lon) }
        let centerResult = (input != nil && centerLine != nil) ? Berthing.evaluate(input!, line: centerLine!, keyPointMode: kpMode) : nil
        let worst = ((result?.points ?? []) + (endResult?.points ?? [])).map { Berthing.pointAlert($0) }.max() ?? .ok
        return BerthEval(input: input, reason: reason, stsIssue: stsIssue, line: line, result: result, endLine: endLine, endResult: endResult,
                         centerLine: centerLine, centerResult: centerResult, worst: worst)
    }
}

/// 靠泊告警监视：由 `AppCoordinator` 持有并以 10 Hz 驱动，与任何视图的生命周期无关。
/// 切换 Tab、收起抽屉、视图重建都不会让告警停摆（审核 N-53）；靠泊模式关闭时复位。
@MainActor
final class BerthMonitor {
    private let model: ConnectionModel
    private let store: BerthStore
    private let alarm: BerthAlarm
    private var display: DisplayPrefs?
    private var task: Task<Void, Never>?

    init(model: ConnectionModel, store: BerthStore, alarm: BerthAlarm, display: DisplayPrefs?) {
        self.model = model; self.store = store; self.alarm = alarm; self.display = display
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.step()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }

    private func step() {
        // 回放时靠泊声音一律静音（回放的是历史数据，不应触发实时告警，审核 N-71）
        guard model.berthMode, !model.replaying else { alarm.update(worst: .ok, dataValid: true); return }
        let ev = BerthEvaluator.evaluate(model: model, store: store, display: display)
        alarm.update(worst: ev.worst, dataValid: ev.input != nil && ev.stsIssue == nil)
    }
}
