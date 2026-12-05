import AppKit
import ApusCore

/// 選択範囲の上に出す ⌘K プロンプト。生成が終わると差分プレビューを開き、Accept / Reject / 再指示を選べる
final class InlinePrompt: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    private let status = label("", font: Theme.ui(11.5), color: Theme.faint)
    private let previewRule = RuleView()
    private let diffScroll = NSScrollView()
    private let diffView = DiffTextView()
    private let actionRule = RuleView(Theme.ruleSoft)
    private let actionBar = NSView()
    private let statsLabel = label("", font: Theme.mono(11, .medium), color: Theme.muted)
    private let acceptButton = FlatButton(L("Accept"), symbol: "checkmark")
    private let retryButton = FlatButton(L("Retry"), symbol: "arrow.clockwise")
    private let rejectButton = FlatButton(L("Reject"))

    var onSubmit: ((String) -> Void)?
    var onAccept: (() -> Void)?
    var onCancel: (() -> Void)?
    var onResize: ((CGFloat) -> Void)?

    private var shimmer: CAGradientLayer?
    private(set) var hasPreview = false
    override var isFlipped: Bool { true }

    init(isGenerating: Bool = false) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.raised.cgColor
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.borderColor = Theme.dawn.withAlphaComponent(0.45).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.45
        layer?.shadowRadius = 18
        layer?.shadowOffset = CGSize(width: 0, height: -8)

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
            string: isGenerating ? L("Tell Claude what to write here") : L("Tell Claude how to change the selection"),
            attributes: [.font: Theme.serifItalic(14), .foregroundColor: Theme.faint])
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        addSubview(status)
        status.stringValue = isGenerating ? L("⏎ generate   esc cancel") : L("⏎ rewrite   esc cancel")

        previewRule.isHidden = true
        addSubview(previewRule)

        diffScroll.documentView = diffView
        diffScroll.drawsBackground = true
        diffScroll.backgroundColor = Theme.ink
        diffScroll.hasVerticalScroller = true
        diffScroll.hasHorizontalScroller = true
        diffScroll.autohidesScrollers = true
        diffScroll.scrollerStyle = .overlay
        diffScroll.translatesAutoresizingMaskIntoConstraints = false
        diffScroll.isHidden = true
        addSubview(diffScroll)

        actionRule.isHidden = true
        addSubview(actionRule)

        actionBar.translatesAutoresizingMaskIntoConstraints = false
        actionBar.isHidden = true
        addSubview(actionBar)

        acceptButton.isProminent = true
        acceptButton.keyHint = "⌘⏎"
        acceptButton.onClick = { [weak self] in self?.onAccept?() }
        retryButton.onClick = { [weak self] in
            guard let self else { return }
            let text = self.field.stringValue.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { self.onSubmit?(text) }
        }
        rejectButton.keyHint = "Esc"
        rejectButton.onClick = { [weak self] in self?.onCancel?() }

        let buttons = NSStackView(views: [rejectButton, retryButton, acceptButton])
        buttons.spacing = 6
        buttons.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(statsLabel)
        actionBar.addSubview(buttons)

        NSLayoutConstraint.activate([
            glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            glyph.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            field.leadingAnchor.constraint(equalTo: glyph.trailingAnchor, constant: 10),
            field.centerYAnchor.constraint(equalTo: glyph.centerYAnchor),
            field.trailingAnchor.constraint(equalTo: status.leadingAnchor, constant: -10),
            status.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            status.centerYAnchor.constraint(equalTo: glyph.centerYAnchor),

            previewRule.topAnchor.constraint(equalTo: topAnchor, constant: 42),
            previewRule.leadingAnchor.constraint(equalTo: leadingAnchor),
            previewRule.trailingAnchor.constraint(equalTo: trailingAnchor),
            previewRule.heightAnchor.constraint(equalToConstant: 1),

            diffScroll.topAnchor.constraint(equalTo: previewRule.bottomAnchor),
            diffScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            diffScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            diffScroll.bottomAnchor.constraint(equalTo: actionRule.topAnchor),

            actionRule.leadingAnchor.constraint(equalTo: leadingAnchor),
            actionRule.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionRule.bottomAnchor.constraint(equalTo: actionBar.topAnchor),
            actionRule.heightAnchor.constraint(equalToConstant: 1),

            actionBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            actionBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            actionBar.heightAnchor.constraint(equalToConstant: 36),

            statsLabel.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 14),
            statsLabel.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),
            buttons.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -10),
            buttons.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),
        ])
        status.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }

    func showPreview(old: String, new: String) {
        setWorking(false)
        hasPreview = true
        let cleanOld = old.hasSuffix("\n") ? String(old.dropLast()) : old
        let cleanNew = new.hasSuffix("\n") ? String(new.dropLast()) : new
        let lines = LineDiff.folded(LineDiff.diff(old: cleanOld, new: cleanNew), context: 2)
        let stats = LineDiff.stats(lines)
        let summary = NSMutableAttributedString(string: "+\(stats.added) ", attributes: [.font: Theme.mono(11, .medium), .foregroundColor: Theme.ok])
        summary.append(NSAttributedString(string: "−\(stats.removed)", attributes: [.font: Theme.mono(11, .medium), .foregroundColor: Theme.error]))
        statsLabel.attributedStringValue = summary

        previewRule.isHidden = false
        diffScroll.isHidden = false
        actionRule.isHidden = false
        actionBar.isHidden = false
        status.stringValue = L("⏎ refine")
        status.textColor = Theme.muted

        let diffHeight = min(240, max(72, CGFloat(lines.count) * DiffTextView.rowHeight + 24))
        let totalHeight = 42 + 1 + diffHeight + 1 + 36
        onResize?(totalHeight)
        layoutSubtreeIfNeeded()
        diffView.display(lines, in: diffScroll)
        window?.makeFirstResponder(self)
    }

    override func layout() {
        super.layout()
        if hasPreview {
            let width = max(diffScroll.contentSize.width, diffView.contentWidth)
            if abs(diffView.frame.width - width) > 0.5 {
                diffView.frame.size.width = width
                diffView.needsDisplay = true
            }
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(insertNewline(_:)) {
            if hasPreview, NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                onAccept?()
                return true
            }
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

    override func keyDown(with event: NSEvent) {
        if hasPreview {
            if event.keyCode == 36 || event.keyCode == 76 {  // Return / ⌘Return
                onAccept?()
                return
            }
            if event.keyCode == 53 {  // Esc
                onCancel?()
                return
            }
        }
        super.keyDown(with: event)
    }

    override var acceptsFirstResponder: Bool { hasPreview }

    func setWorking(_ working: Bool) {
        field.isEditable = !working
        if working {
            hasPreview = false
            previewRule.isHidden = true
            diffScroll.isHidden = true
            actionRule.isHidden = true
            actionBar.isHidden = true
            onResize?(42)
        }
        status.stringValue = working ? L("Rewriting…   esc cancel") : L("⏎ rewrite   esc cancel")
        status.textColor = working ? Theme.dawn : Theme.faint
        if working, !Theme.reduceMotion {
            let gradient = CAGradientLayer()
            gradient.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 42)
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
