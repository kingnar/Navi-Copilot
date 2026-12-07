import UIKit

/// 窗口级调光层：夜晚 / 红光模式下，在整个窗口最上层叠一层「正片叠底」纯色，
/// 把底图（含在线矢量样式）、系统控件、标签栏、弹出页一起压暗 / 染红，
/// 不依赖各底图自身配色；不拦截触摸。
@MainActor
final class ThemeVeil {
    static let shared = ThemeVeil()

    private final class PassthroughView: UIView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
    }

    private var view: PassthroughView?

    /// - Parameters:
    ///   - mode: 白天不叠层；夜晚压暗并去蓝；红光只留红色通道。
    ///   - level: 亮度 0.15…1（越小越暗）。
    func apply(mode: ThemeMode, level: Double) {
        guard let window = Self.keyWindow() else { return }
        let l = CGFloat(min(max(level, 0.15), 1))
        let colour: UIColor?
        switch mode {
        case .day: colour = nil
        case .dusk: colour = UIColor(red: l, green: l * 0.95, blue: l * 0.82, alpha: 1)   // 去蓝：保暗适应
        case .night: colour = UIColor(red: min(1, l * 1.5 + 0.15), green: 0, blue: 0, alpha: 1)   // 红光：绿、蓝通道全关
        }
        guard let colour else { view?.removeFromSuperview(); view = nil; return }
        let v: PassthroughView
        if let e = view, e.superview === window { v = e }
        else {
            v = PassthroughView(frame: window.bounds)
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            v.isUserInteractionEnabled = false
            v.layer.compositingFilter = "multiplyBlendMode"
            v.layer.zPosition = 1_000_000   // 新弹出的页面加到窗口后仍在其上
            window.addSubview(v)
            view = v
        }
        v.backgroundColor = colour
        window.bringSubviewToFront(v)
    }

    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first
    }
}
