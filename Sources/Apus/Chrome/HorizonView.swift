import AppKit
import ApusCore

/// ウィンドウ上端の細い地平線。アプリでいちばん目立たせる場所はここだけ。
/// 何かが進んでいる間（Claude が考えている、ビルドしている）は、光の点がアマツバメのように滑っていく
final class HorizonView: NSView {
    enum Mode: Equatable { case idle, working(NSColor), success, failure }

    private let base = CAGradientLayer()
    private let comet = CAGradientLayer()
    private let glow = CALayer()
    private(set) var mode: Mode = .idle

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        base.startPoint = CGPoint(x: 0, y: 0.5)
        base.endPoint = CGPoint(x: 1, y: 0.5)
        setBaseColors(intensity: 1)
        layer?.addSublayer(base)

        comet.startPoint = CGPoint(x: 0, y: 0.5)
        comet.endPoint = CGPoint(x: 1, y: 0.5)
        comet.opacity = 0
        layer?.addSublayer(comet)

        glow.opacity = 0
        glow.shadowOpacity = 1
        glow.shadowRadius = 6
        glow.shadowOffset = .zero
        layer?.addSublayer(glow)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setBaseColors(intensity: CGFloat) {
        // 地平線は中央より少し右で明るい。日の沈んだ方角
        base.colors = [
            Theme.sky.withAlphaComponent(0.05 * intensity).cgColor,
            Theme.sky.withAlphaComponent(0.22 * intensity).cgColor,
            Theme.dawn.withAlphaComponent(0.55 * intensity).cgColor,
            Theme.dawn.withAlphaComponent(0.08 * intensity).cgColor,
        ]
        base.locations = [0, 0.42, 0.68, 1]
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.frame = bounds
        comet.frame = NSRect(x: -220, y: 0, width: 220, height: bounds.height)
        glow.frame = NSRect(x: -40, y: 0, width: 40, height: bounds.height)
        CATransaction.commit()
        if case .working = mode { restartFlight() }
    }

    func set(_ newMode: Mode) {
        guard newMode != mode else { return }
        mode = newMode
        switch newMode {
        case .idle:
            stopFlight()
        case .working(let color):
            comet.colors = [
                color.withAlphaComponent(0).cgColor, color.withAlphaComponent(0.35).cgColor,
                color.withAlphaComponent(1).cgColor, NSColor.white.withAlphaComponent(0.95).cgColor,
            ]
            comet.locations = [0, 0.55, 0.94, 1]
            glow.backgroundColor = color.cgColor
            glow.shadowColor = color.cgColor
            restartFlight()
        case .success:
            stopFlight()
            sweep(Theme.dawn)
        case .failure:
            stopFlight()
            sweep(Theme.error)
        }
    }

    private func restartFlight() {
        comet.removeAllAnimations()
        glow.removeAllAnimations()
        comet.opacity = 1
        glow.opacity = Theme.reduceMotion ? 0 : 0.8
        guard bounds.width > 0 else { return }
        if Theme.reduceMotion {
            // 動きを減らす設定では、光跡を中央に止めて明るさだけで示す
            comet.position = CGPoint(x: bounds.midX, y: bounds.midY)
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.4
            pulse.toValue = 1
            pulse.duration = 1.2
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            comet.add(pulse, forKey: "pulse")
            return
        }
        // 一定速度ではなく、羽ばたいて滑空するような緩急をつける
        let flight = CAKeyframeAnimation(keyPath: "position.x")
        let w = bounds.width
        flight.values = [-110, w * 0.18, w * 0.52, w * 0.78, w + 110]
        flight.keyTimes = [0, 0.18, 0.5, 0.74, 1]
        flight.timingFunctions = [
            CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(controlPoints: 0.3, 0.6, 0.4, 1),
            CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeIn),
        ]
        flight.duration = 2.4
        flight.repeatCount = .infinity
        comet.add(flight, forKey: "flight")
        let glowFlight = flight.copy() as! CAKeyframeAnimation
        glowFlight.values = [-20, w * 0.18 + 90, w * 0.52 + 90, w * 0.78 + 90, w + 200]
        glow.add(glowFlight, forKey: "flight")
    }

    private func stopFlight() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.35)
        comet.opacity = 0
        glow.opacity = 0
        CATransaction.commit()
        comet.removeAnimation(forKey: "flight")
        comet.removeAnimation(forKey: "pulse")
        glow.removeAllAnimations()
    }

    /// 終わったことを、線全体が一度だけ明るくなって伝える
    private func sweep(_ color: NSColor) {
        let flashLayer = CALayer()
        flashLayer.frame = bounds
        flashLayer.backgroundColor = color.cgColor
        flashLayer.opacity = 0
        layer?.addSublayer(flashLayer)
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [0, 0.9, 0]
        animation.keyTimes = [0, 0.15, 1]
        animation.duration = Theme.reduceMotion ? 0.6 : 1.4
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            flashLayer.removeFromSuperlayer()
            if self?.mode == .success || self?.mode == .failure { self?.mode = .idle }
        }
        flashLayer.add(animation, forKey: "sweep")
        CATransaction.commit()
    }
}
