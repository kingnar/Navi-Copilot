import AVFoundation
import UIKit
import Observation
import NaviCore

/// 靠泊告警声音：危险级每 1.5 s 响一声，可确认静音，降到危险以下后自动复位。
/// 走 `.playback` 会话（静音键下也响），不独占（`.duckOthers`）。视觉告警仍是主通道。
@MainActor
@Observable
final class BerthAlarm {
    var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "berthSound") } }
    private(set) var acknowledged = false
    private(set) var sounding = false
    @ObservationIgnored private var lastBeep = Date.distantPast

    /// ROT 声音：转首时按节拍发声，右转高音、左转低音，转得越快越密（|ROT| < 2°/min 不响）。
    var rotSound: Bool { didSet { UserDefaults.standard.set(rotSound, forKey: "rotSound") } }
    @ObservationIgnored private var lastRot = Date.distantPast
    @ObservationIgnored private var players: [Int: AVAudioPlayer] = [:]

    /// 系统输出音量过低（< 20%）：靠泊页常驻横幅，提醒声音可能听不到（FMEA #8）。由 KVO 实时同步（审 P15）。
    private(set) var lowVolume = false
    @ObservationIgnored private var volumeObs: NSKeyValueObservation?
    @ObservationIgnored private var interruptObs: NSObjectProtocol?
    @ObservationIgnored private var deactivateTask: Task<Void, Never>?

    init() {
        enabled = UserDefaults.standard.object(forKey: "berthSound") as? Bool ?? true
        rotSound = UserDefaults.standard.object(forKey: "rotSound") as? Bool ?? false
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, options: [.duckOthers])
        lowVolume = s.outputVolume < 0.2
        volumeObs = s.observe(\.outputVolume, options: [.new]) { [weak self] sess, _ in
            let low = sess.outputVolume < 0.2
            Task { @MainActor in self?.lowVolume = low }
        }
        // 来电 / 其他 App 打断结束后重新激活会话，否则告警可能永久失声
        interruptObs = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            if let v = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, AVAudioSession.InterruptionType(rawValue: v) == .ended {
                try? AVAudioSession.sharedInstance().setActive(true)
            }
        }
    }

    func rotUpdate(_ snap: OwnShipSnapshot) {
        guard rotSound, let r = snap.rot, r.fresh, case .degPerMin(let v) = r.value, abs(v) >= 2 else { return }
        let gap = min(4, max(0.8, 4 - abs(v) / 15))
        guard Date().timeIntervalSince(lastRot) >= gap else { return }
        lastRot = Date()
        play(freq: v > 0 ? 1000 : 600)
    }

    /// 数据丢失告警：靠泊评估此前处于注意 / 危险，输入随后失效（位置 / 速度 / 艏向过期等）时，
    /// 不得当作「一切正常」而静音复位，改用另一音调持续提示（审核 N-54）。
    private(set) var dataLost = false
    private(set) var dataLostAcknowledged = false
    /// 走锚告警通道（审核 N-01）。
    private(set) var anchorSounding = false
    private(set) var anchorAcknowledged = false
    /// 锚更位置失效（持续超过宽限期）：独立音调、可确认，位置恢复自动复位（审核 C-03）。
    private(set) var anchorDataLost = false
    private(set) var anchorLostAcknowledged = false
    @ObservationIgnored private var anchorLoss = AnchorLossMonitor()
    @ObservationIgnored private var lastAnchorLostBeep = Date.distantPast
    @ObservationIgnored private var belowDangerSince: Date?
    @ObservationIgnored private var lastBadAt: Date?
    @ObservationIgnored private var lastLostBeep = Date.distantPast
    @ObservationIgnored private var lastAnchorBeep = Date.distantPast
    /// 降到危险以下须持续这么久才复位「已确认」，防止阈值附近抖动反复重响（审核 N-59）。默认值待实录标定。
    static let resetHysteresisSeconds = 3.0
    /// 此前多久内曾处于注意 / 危险，才把数据失效视为「数据丢失」。
    static let lostWindowSeconds = 30.0

    func acknowledge() {
        acknowledged = true; sounding = false; players[880]?.stop()
        if dataLost { dataLostAcknowledged = true }
        scheduleDeactivate()
    }

    func acknowledgeAnchor() { anchorAcknowledged = true; anchorSounding = false; players[700]?.stop() }
    /// 确认「锚更数据丢失」横幅：同时静音此刻正在响的走锚音（位置失效时走锚横幅不显示，否则无处确认）。
    /// 仅在确有走锚告警时才置 `anchorAcknowledged`，避免位置恢复后把真实走锚误静音。
    func acknowledgeAnchorLoss() {
        anchorLoss.acknowledge()
        syncAnchorLoss()
        players[520]?.stop()
        if anchorSounding { acknowledgeAnchor() }
    }
    func resetAnchor() {
        anchorAcknowledged = false; anchorSounding = false; players[700]?.stop()
        anchorLoss.reset()
        syncAnchorLoss()
        players[520]?.stop()
    }
    private func syncAnchorLoss() {
        if anchorDataLost != anchorLoss.lost { anchorDataLost = anchorLoss.lost }
        if anchorLostAcknowledged != anchorLoss.acknowledged { anchorLostAcknowledged = anchorLoss.acknowledged }
    }

    /// 走锚告警：每 2 s 一声 + 触觉；可确认静音，回到锚位半径内自动复位；走锚途中位置过期保持告警不静默复位。
    /// 位置持续失效超过宽限期（10 s）进入「数据丢失」：另一音调提示，可确认，位置恢复自动复位（审核 C-03）。
    func anchorUpdate(dragging: Bool, active: Bool = true, positionValid: Bool = true) {
        guard active else { resetAnchor(); return }
        anchorLoss.update(positionValid: positionValid, at: ProcessInfo.processInfo.systemUptime)
        syncAnchorLoss()
        if !positionValid {
            if anchorSounding, !anchorAcknowledged, enabled, Date().timeIntervalSince(lastAnchorBeep) >= 2.0 {
                lastAnchorBeep = Date()
                play(freq: 700); haptic()
            }
            if anchorLoss.shouldAlert, enabled, Date().timeIntervalSince(lastAnchorLostBeep) >= 2.0 {
                lastAnchorLostBeep = Date()
                play(freq: 520); haptic()
            }
            return
        }
        guard dragging else {
            anchorSounding = false; anchorAcknowledged = false
            return
        }
        guard !anchorAcknowledged else { return }
        anchorSounding = true
        guard enabled, Date().timeIntervalSince(lastAnchorBeep) >= 2.0 else { return }
        lastAnchorBeep = Date()
        play(freq: 700); haptic()
    }

    /// 每个监视周期调用：`worst` 为所有关键点中最严重的等级；`dataValid=false` 表示输入已失效。
    func update(worst: BerthAlert, dataValid: Bool = true) {
        let now = Date()
        guard dataValid else {
            if let t = lastBadAt, now.timeIntervalSince(t) < Self.lostWindowSeconds { dataLost = true }
            if sounding { sounding = false }
            if dataLost, enabled, !dataLostAcknowledged, now.timeIntervalSince(lastLostBeep) >= 2.0 {
                lastLostBeep = now
                play(freq: 600); haptic()
            }
            return   // 不复位 acknowledged：数据回来时若仍危险不应重新炸响
        }
        dataLost = false; dataLostAcknowledged = false
        if worst >= .caution { lastBadAt = now }
        guard worst == .danger else {
            if sounding { sounding = false; scheduleDeactivate() }
            if acknowledged {
                if belowDangerSince == nil { belowDangerSince = now }
                if let t = belowDangerSince, now.timeIntervalSince(t) >= Self.resetHysteresisSeconds { acknowledged = false; belowDangerSince = nil }
            }
            return
        }
        belowDangerSince = nil
        guard enabled, !acknowledged else { return }
        sounding = true
        guard now.timeIntervalSince(lastBeep) >= 1.5 else { return }
        lastBeep = now
        beep(); haptic()
    }

    private func haptic() { UINotificationFeedbackGenerator().notificationOccurred(.error) }

    private func scheduleDeactivate() {
        deactivateTask?.cancel()
        deactivateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, self?.sounding != true else { return }
            let busy = self?.players.values.contains(where: \.isPlaying) ?? false
            if !busy { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
    }

    /// 最近一次发声结果：试听时显示给用户（播放器建不起来或系统拒绝播放时不再静默）。
    private(set) var lastSoundStatus: String?

    /// 试听：连响 3 声（间隔 1.5 s），不看声音开关与确认状态，用于上船前检查音量、静音键与中断。
    func preview() {
        Task { @MainActor in
            for i in 0..<3 { beep(); if i < 2 { try? await Task.sleep(for: .seconds(1.5)) } }
        }
    }

    /// 单次提示音（如 XTE 告警）；遵守声音开关。
    func beepOnce() { if enabled { beep() } }

    private func beep() { play(freq: 880) }

    private func play(freq: Int) {
        deactivateTask?.cancel()
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playback, options: [.duckOthers])
            try s.setActive(true)
        } catch { lastSoundStatus = "音频会话失败：\(error.localizedDescription)"; return }
        if players[freq] == nil {
            do { players[freq] = try AVAudioPlayer(data: Self.tone(freq: freq)) }
            catch { lastSoundStatus = "播放器创建失败：\(error.localizedDescription)"; return }
        }
        let player = players[freq]
        player?.currentTime = 0
        lastSoundStatus = (player?.play() == true) ? "已发声（音量 \(Int(s.outputVolume * 100))%）" : "系统拒绝播放（可能被来电或其他音频占用）"
    }

    /// 0.35 s、880 Hz 方波感正弦的 16-bit PCM WAV（内存生成，无外部资源）。
    private static func tone(freq: Int = 880) -> Data {
        let rate = 22050, n = Int(Double(rate) * 0.35)
        var pcm = Data()
        for i in 0..<n {
            let env = min(1, Double(min(i, n - i)) / 400)
            let v = Int16(sin(2 * .pi * Double(freq) * Double(i) / Double(rate)) * 0.6 * env * 32767)
            withUnsafeBytes(of: v.littleEndian) { pcm.append(contentsOf: $0) }
        }
        func le32(_ x: Int) -> Data { withUnsafeBytes(of: UInt32(x).littleEndian) { Data($0) } }
        func le16(_ x: Int) -> Data { withUnsafeBytes(of: UInt16(x).littleEndian) { Data($0) } }
        var d = Data("RIFF".utf8); d += le32(36 + pcm.count); d += Data("WAVEfmt ".utf8)
        d += le32(16); d += le16(1); d += le16(1); d += le32(rate); d += le32(rate * 2); d += le16(2); d += le16(16)
        d += Data("data".utf8); d += le32(pcm.count); d += pcm
        return d
    }
}
