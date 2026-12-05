import AppKit
import ApusCore

/// Ask / Edit の切り替え。Claude にファイルを書き換えさせるかどうか
final class ModeToggle: NSView {
    var mode: AgentMode = .edit { didSet { needsDisplay = true; onChange?(mode) } }
    var onChange: ((AgentMode) -> Void)?
    override var intrinsicContentSize: NSSize { NSSize(width: 92, height: 24) }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = L("Ask: Claude only reads. Edit: Claude may change files in this project and run swift build/test.")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        Theme.ruleSoft.setFill()
        outer.fill()
        let half = bounds.width / 2
        let selected = NSRect(x: mode == .ask ? 2 : half, y: 2, width: half - 2, height: bounds.height - 4)
        (mode == .edit ? Theme.dawn.withAlphaComponent(0.16) : Theme.sky.withAlphaComponent(0.16)).setFill()
        NSBezierPath(roundedRect: selected, xRadius: 4.5, yRadius: 4.5).fill()
        for (index, title) in [L("Ask"), L("Edit")].enumerated() {
            let active = (index == 0) == (mode == .ask)
            let color = active ? (mode == .edit ? Theme.dawn : Theme.sky) : Theme.muted
            let attrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(11, .medium), .foregroundColor: color]
            let size = (title as NSString).size(withAttributes: attrs)
            let x = CGFloat(index) * half + (half - size.width) / 2
            (title as NSString).draw(at: NSPoint(x: x, y: (bounds.height - size.height) / 2), withAttributes: attrs)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        mode = point.x < bounds.width / 2 ? .ask : .edit
    }
}

/// 入力欄。⏎ で送り、⇧⏎ で改行。中身に合わせて高さが伸びる
final class ComposerView: NSView, NSTextViewDelegate {
    let textView = PlaceholderTextView()
    private let scroll = NSScrollView()
    private let sendButton = FlatButton("", symbol: "arrow.up")
    private let hint = label(L("⏎ send   ⇧⏎ new line"), font: Theme.ui(10.5), color: Theme.faint)
    private var heightConstraint: NSLayoutConstraint!
    var onSubmit: ((String) -> Void)?
    var onStop: (() -> Void)?
    var placeholder: String {
        get { textView.placeholder }
        set { textView.placeholder = newValue; textView.needsDisplay = true }
    }
    var isRunning = false {
        didSet {
            sendButton.symbol = isRunning ? "stop.fill" : "arrow.up"
            sendButton.isProminent = isRunning
            hint.stringValue = isRunning ? L("⌘. stop") : L("⏎ send   ⇧⏎ new line")
        }
    }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let field = SurfaceView(Theme.raised)
        field.layer?.cornerRadius = 10
        field.layer?.borderWidth = 1
        field.layer?.borderColor = Theme.rule.cgColor
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)

        textView.delegate = self
        textView.isRichText = false
        textView.font = Theme.ui(13)
        textView.textColor = Theme.text
        textView.insertionPointColor = Theme.dawn
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.placeholder = L("Describe a change…")
        textView.setAccessibilityLabel(L("Message Claude"))
        textView.typingAttributes = [.font: Theme.ui(13), .foregroundColor: Theme.text]
        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false
        field.addSubview(scroll)
        sendButton.onClick = { [weak self] in
            guard let self else { return }
            if self.isRunning { self.onStop?() } else { self.onSubmit?(self.textView.string) }
        }
        sendButton.toolTip = L("Send (⏎)")
        field.addSubview(sendButton)
        addSubview(hint)

        heightConstraint = scroll.heightAnchor.constraint(equalToConstant: 38)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: field.topAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -2),
            scroll.bottomAnchor.constraint(equalTo: field.bottomAnchor, constant: -2),
            heightConstraint,
            sendButton.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -6),
            sendButton.bottomAnchor.constraint(equalTo: field.bottomAnchor, constant: -7),
            sendButton.widthAnchor.constraint(equalToConstant: 28),
            hint.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 6),
            hint.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 4),
            hint.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else if !isRunning {
                onSubmit?(textView.string)
            }
            return true
        }
        return false
    }

    func textDidChange(_ notification: Notification) {
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        layoutManager.ensureLayout(for: container)
        let height = layoutManager.usedRect(for: container).height + 16
        heightConstraint.constant = min(180, max(38, height))
        textView.needsDisplay = true
    }

    func clear() {
        textView.string = ""
        textDidChange(Notification(name: NSText.didChangeNotification))
    }
}

final class PlaceholderTextView: NSTextView {
    var placeholder = ""
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: Theme.serifItalic(13.5), .foregroundColor: Theme.faint]
        (placeholder as NSString).draw(at: NSPoint(x: textContainerInset.width + 5, y: textContainerInset.height), withAttributes: attrs)
    }
}
