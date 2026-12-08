import AVFoundation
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

    func acknowledge() { acknowledged = true; sounding = false; players[880]?.stop(); scheduleDeactivate() }

    /// 每个仪表刷新周期调用：`worst` 为所有关键点中最严重的等级。
    func update(worst: BerthAlert) {
        guard worst == .danger else {
            if acknowledged { acknowledged = false }
            if sounding { sounding = false; scheduleDeactivate() }
            return
        }
        guard enabled, !acknowledged else { return }
        sounding = true
        guard Date().timeIntervalSince(lastBeep) >= 1.5 else { return }
        lastBeep = Date()
        beep()
    }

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
