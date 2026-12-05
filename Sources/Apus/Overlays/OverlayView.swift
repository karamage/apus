import AppKit
import ApusCore

/// ウィンドウの上に重ねる層の共通部分。背景を暗くして、外をクリックしたら閉じる
class OverlayView: NSView {
    var onDismiss: (() -> Void)?
    let card = SurfaceView(Theme.raised)
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.hex(0x05080F, 0.45).cgColor
        card.layer?.cornerRadius = 12
        card.layer?.borderWidth = 1
        card.layer?.borderColor = Theme.rule.cgColor
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.5
        card.layer?.shadowRadius = 30
        card.layer?.shadowOffset = CGSize(width: 0, height: -12)
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        if !card.frame.contains(convert(event.locationInWindow, from: nil)) { dismiss() }
    }

    func present(in parent: NSView) {
        frame = parent.bounds
        autoresizingMask = [.width, .height]
        parent.addSubview(self)
        guard !Theme.reduceMotion else { return }
        // 開くときだけ、少し下から浮かび上がる。何が開いたかが目で追える
        alphaValue = 0
        card.layer?.transform = CATransform3DMakeTranslation(0, 6, 0)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            animator().alphaValue = 1
        }
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = 6
        rise.toValue = 0
        rise.duration = 0.2
        rise.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        card.layer?.add(rise, forKey: "rise")
        card.layer?.transform = CATransform3DIdentity
    }

    func dismiss() {
        removeFromSuperview()
        onDismiss?()
    }
}
