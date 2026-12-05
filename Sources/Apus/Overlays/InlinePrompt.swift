import AppKit
import ApusCore

/// 選択範囲の上に出す 1 行の入力欄。選んだコードを Claude に書き換えてもらう
final class InlinePrompt: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    private let status = label("", font: Theme.ui(11.5), color: Theme.faint)
    var onSubmit: ((String) -> Void)?
    var onCancel: (() -> Void)?
    private var shimmer: CAGradientLayer?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.raised.cgColor
        layer?.cornerRadius = 9
        layer?.borderWidth = 1
        layer?.borderColor = Theme.dawn.withAlphaComponent(0.45).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.45
        layer?.shadowRadius = 16
        layer?.shadowOffset = CGSize(width: 0, height: -6)
        let glyph = NSImageView(image: Theme.symbol("sparkle", 12, .medium)?.tinted(Theme.dawn) ?? NSImage())
        glyph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glyph)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.ui(13.5)
        field.textColor = Theme.text
        field.delegate = self
        field.placeholderAttributedString = NSAttributedString(
            string: L("Tell Claude how to change the selection"), attributes: [.font: Theme.serifItalic(14), .foregroundColor: Theme.faint])
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        addSubview(status)
        status.stringValue = L("⏎ rewrite   esc cancel")
        NSLayoutConstraint.activate([
            glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.leadingAnchor.constraint(equalTo: glyph.trailingAnchor, constant: 10),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.trailingAnchor.constraint(equalTo: status.leadingAnchor, constant: -10),
            status.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            status.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        status.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(insertNewline(_:)) {
            let text = field.stringValue.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { onSubmit?(text) }
            return true
        }
        if selector == #selector(cancelOperation(_:)) {
            onCancel?()
            return true
        }
        return false
    }

    func setWorking(_ working: Bool) {
        field.isEditable = !working
        status.stringValue = working ? L("Rewriting…   esc cancel") : L("⏎ rewrite   esc cancel")
        status.textColor = working ? Theme.dawn : Theme.faint
        if working, !Theme.reduceMotion {
            let gradient = CAGradientLayer()
            gradient.frame = bounds
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.5)
            gradient.colors = [NSColor.clear.cgColor, Theme.dawn.withAlphaComponent(0.10).cgColor, NSColor.clear.cgColor]
            gradient.locations = [0, 0.5, 1]
            gradient.cornerRadius = 9
            let move = CABasicAnimation(keyPath: "locations")
            move.fromValue = [-0.4, -0.2, 0]
            move.toValue = [1, 1.2, 1.4]
            move.duration = 1.3
            move.repeatCount = .infinity
            gradient.add(move, forKey: "shimmer")
            layer?.addSublayer(gradient)
            shimmer = gradient
        } else {
            shimmer?.removeFromSuperlayer()
            shimmer = nil
        }
    }
}
