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

/// Composer に添付するコンテキスト（ファイル・選択範囲・エラー・Git 差分）
enum ContextAttachment: Equatable {
    case file(String)
    case selection(path: String, firstLine: Int, lastLine: Int, text: String)
    case errors
    case gitDiff
    case openTabs

    var label: String {
        switch self {
        case .file(let path): return (path as NSString).lastPathComponent
        case .selection(let path, let first, let last, _):
            let name = (path as NSString).lastPathComponent
            return first == last ? "\(name):\(first)" : "\(name):\(first)–\(last)"
        case .errors: return "@errors"
        case .gitDiff: return "@git"
        case .openTabs: return "@open"
        }
    }

    var isAccent: Bool {
        switch self {
        case .selection, .errors: return true
        default: return false
        }
    }
}

/// 入力欄。⏎ で送り、⇧⏎ で改行、@ でファイルやエラーを添付、⇧Tab で Ask/Edit 切替、↑↓ で履歴参照
final class ComposerView: NSView, NSTextViewDelegate {
    let textView = PlaceholderTextView()
    private let scroll = NSScrollView()
    private let contextStrip = ContextStripView()
    private let sendButton = FlatButton("", symbol: "arrow.up")
    private let mentionButton = FlatButton("@")
    private let hint = label(L("⏎ send   ⇧⏎ newline   @ context   ⇧Tab mode"), font: Theme.ui(10), color: Theme.faint)
    private var heightConstraint: NSLayoutConstraint!
    private var contextHeight: NSLayoutConstraint!
    private let mentionPopup = MentionPopup()
    private var mentionRange: NSRange?
    private var history: [String] = []
    private var historyIndex: Int?
    private var draftBeforeHistory = ""

    var attachments: [ContextAttachment] = [] { didSet { refreshContextStrip() } }
    var activeFileLabel: String? { didSet { refreshContextStrip() } }
    var includeActiveFile = true { didSet { refreshContextStrip() } }
    var filesProvider: (() -> [String])?

    var onSubmit: ((String) -> Void)?
    var onStop: (() -> Void)?
    var onToggleMode: (() -> Void)?

    var placeholder: String {
        get { textView.placeholder }
        set { textView.placeholder = newValue; textView.needsDisplay = true }
    }
    var isRunning = false {
        didSet {
            sendButton.symbol = isRunning ? "stop.fill" : "arrow.up"
            sendButton.isProminent = isRunning
            hint.stringValue = isRunning ? L("⌘. stop") : L("⏎ send   ⇧⏎ newline   @ context   ⇧Tab mode")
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

        contextStrip.translatesAutoresizingMaskIntoConstraints = false
        contextStrip.onRemove = { [weak self] index in self?.removeChip(at: index) }
        field.addSubview(contextStrip)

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

        mentionButton.labelFont = Theme.mono(12, .semibold)
        mentionButton.toolTip = L("Attach file or context (@)")
        mentionButton.onClick = { [weak self] in self?.openMentionPicker() }
        field.addSubview(mentionButton)

        sendButton.onClick = { [weak self] in
            guard let self else { return }
            if self.isRunning { self.onStop?() } else { self.submitCurrent() }
        }
        sendButton.toolTip = L("Send (⏎)")
        field.addSubview(sendButton)
        addSubview(hint)

        mentionPopup.onPick = { [weak self] attachment in self?.acceptMention(attachment) }

        contextHeight = contextStrip.heightAnchor.constraint(equalToConstant: 0)
        heightConstraint = scroll.heightAnchor.constraint(equalToConstant: 38)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            contextStrip.topAnchor.constraint(equalTo: field.topAnchor, constant: 6),
            contextStrip.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 8),
            contextStrip.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -8),
            contextHeight,

            scroll.topAnchor.constraint(equalTo: contextStrip.bottomAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: mentionButton.leadingAnchor, constant: -2),
            scroll.bottomAnchor.constraint(equalTo: field.bottomAnchor, constant: -2),
            heightConstraint,

            mentionButton.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -2),
            mentionButton.bottomAnchor.constraint(equalTo: field.bottomAnchor, constant: -7),
            mentionButton.widthAnchor.constraint(equalToConstant: 26),

            sendButton.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -6),
            sendButton.bottomAnchor.constraint(equalTo: field.bottomAnchor, constant: -7),
            sendButton.widthAnchor.constraint(equalToConstant: 28),

            hint.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 5),
            hint.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 4),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: field.trailingAnchor, constant: -4),
            hint.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func addAttachment(_ attachment: ContextAttachment) {
        if case .selection = attachment {
            // 同じ場所の重複選択は差し替える
            attachments.removeAll { if case .selection = $0 { return true }; return false }
        }
        if !attachments.contains(attachment) {
            attachments.append(attachment)
        }
    }

    private func removeChip(at index: Int) {
        let hasActiveChip = includeActiveFile && activeFileLabel != nil && !attachments.contains { if case .selection = $0 { return true }; return false }
        if hasActiveChip {
            if index == 0 {
                includeActiveFile = false
                return
            }
            let attachIdx = index - 1
            if attachments.indices.contains(attachIdx) { attachments.remove(at: attachIdx) }
        } else if attachments.indices.contains(index) {
            attachments.remove(at: index)
        }
    }

    private func refreshContextStrip() {
        var chips: [ContextStripView.Chip] = []
        let hasPinnedSelection = attachments.contains { if case .selection = $0 { return true }; return false }
        if includeActiveFile, let activeFileLabel, !activeFileLabel.isEmpty, !hasPinnedSelection {
            chips.append(ContextStripView.Chip(title: activeFileLabel, accent: false, implicit: true))
        }
        for attachment in attachments {
            chips.append(ContextStripView.Chip(title: attachment.label, accent: attachment.isAccent, implicit: false))
        }
        contextStrip.chips = chips
        contextHeight.constant = chips.isEmpty ? 0 : 24
        needsLayout = true
    }

    private func submitCurrent() {
        let raw = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if history.last != raw { history.append(raw) }
        if history.count > 50 { history.removeFirst() }
        historyIndex = nil
        mentionPopup.hide()
        onSubmit?(raw)
    }

    private func openMentionPicker() {
        window?.makeFirstResponder(textView)
        let loc = textView.selectedRange().location
        textView.insertText("@", replacementRange: NSRange(location: loc, length: 0))
    }

    private func acceptMention(_ attachment: ContextAttachment) {
        mentionPopup.hide()
        if let range = mentionRange, NSMaxRange(range) <= (textView.string as NSString).length {
            textView.insertText("", replacementRange: range)
        }
        mentionRange = nil
        addAttachment(attachment)
    }

    private func updateMentionPopup() {
        guard let window else { return }
        let ns = textView.string as NSString
        let caret = textView.selectedRange().location
        guard caret <= ns.length else { mentionPopup.hide(); return }
        // カーソルから左に遡って @ トークンを探す
        var start = caret
        while start > 0 {
            let c = ns.character(at: start - 1)
            if c == 0x20 || c == 0x0A || c == 0x09 { break }
            start -= 1
        }
        guard start < caret, ns.character(at: start) == 0x40 else {  // '@'
            mentionRange = nil
            mentionPopup.hide()
            return
        }
        // @ の直前が行頭または空白のときだけ補完する（メールアドレス等では出さない）
        if start > 0 {
            let prev = ns.character(at: start - 1)
            if prev != 0x20 && prev != 0x0A && prev != 0x09 {
                mentionRange = nil
                mentionPopup.hide()
                return
            }
        }
        let query = ns.substring(with: NSRange(location: start + 1, length: caret - start - 1))
        mentionRange = NSRange(location: start, length: caret - start)
        let anchorInWindow = convert(bounds, to: nil)
        let screenRect = window.convertToScreen(anchorInWindow)
        mentionPopup.present(query: query, files: filesProvider?() ?? [], above: screenRect, in: window)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if mentionPopup.isVisible {
            switch selector {
            case #selector(moveDown(_:)): mentionPopup.move(1); return true
            case #selector(moveUp(_:)): mentionPopup.move(-1); return true
            case #selector(insertNewline(_:)), #selector(insertTab(_:)): mentionPopup.accept(); return true
            case #selector(cancelOperation(_:)): mentionPopup.hide(); return true
            default: break
            }
        }
        if selector == #selector(insertBacktab(_:)) {
            onToggleMode?()
            return true
        }
        if selector == #selector(insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else if !isRunning {
                submitCurrent()
            }
            return true
        }
        if selector == #selector(moveUp(_:)), !history.isEmpty, textView.selectedRange().location == 0 {
            if historyIndex == nil {
                draftBeforeHistory = textView.string
                historyIndex = history.count - 1
            } else if let idx = historyIndex, idx > 0 {
                historyIndex = idx - 1
            }
            if let idx = historyIndex {
                textView.string = history[idx]
                textDidChange(Notification(name: NSText.didChangeNotification))
                textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            }
            return true
        }
        if selector == #selector(moveDown(_:)), let idx = historyIndex, textView.selectedRange().location == (textView.string as NSString).length {
            if idx + 1 < history.count {
                historyIndex = idx + 1
                textView.string = history[idx + 1]
            } else {
                historyIndex = nil
                textView.string = draftBeforeHistory
            }
            textDidChange(Notification(name: NSText.didChangeNotification))
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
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
        updateMentionPopup()
    }

    func clear() {
        mentionPopup.hide()
        mentionRange = nil
        textView.string = ""
        attachments.removeAll()
        includeActiveFile = true
        textDidChange(Notification(name: NSText.didChangeNotification))
    }
}

/// 入力欄の上に並べるコンテキストのチップ帯
private final class ContextStripView: NSView {
    struct Chip { var title: String; var accent: Bool; var implicit: Bool }
    var chips: [Chip] = [] { didSet { needsDisplay = true } }
    var onRemove: ((Int) -> Void)?
    private var chipFrames: [NSRect] = []
    private var closeFrames: [NSRect] = []
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        chipFrames = []
        closeFrames = []
        var x: CGFloat = 0
        let height: CGFloat = 20
        let y: CGFloat = 2
        for chip in chips {
            let font = Theme.mono(10.5, chip.accent ? .medium : .regular)
            let titleWidth = (chip.title as NSString).size(withAttributes: [.font: font]).width
            let width = ceil(titleWidth) + 28
            if x + width > bounds.width, x > 0 { break }
            let rect = NSRect(x: x, y: y, width: width, height: height)
            chipFrames.append(rect)
            let bg = chip.accent ? Theme.dawn.withAlphaComponent(0.14) : Theme.sky.withAlphaComponent(chip.implicit ? 0.08 : 0.14)
            let border = chip.accent ? Theme.dawn.withAlphaComponent(0.32) : Theme.rule
            let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
            bg.setFill()
            path.fill()
            border.setStroke()
            path.lineWidth = 0.75
            path.stroke()

            let textColor = chip.accent ? Theme.dawn : (chip.implicit ? Theme.muted : Theme.text)
            (chip.title as NSString).draw(at: NSPoint(x: x + 7, y: y + 3), withAttributes: [.font: font, .foregroundColor: textColor])

            let closeRect = NSRect(x: rect.maxX - 16, y: y, width: 16, height: height)
            closeFrames.append(closeRect)
            ("×" as NSString).draw(at: NSPoint(x: rect.maxX - 13, y: y + 2), withAttributes: [.font: Theme.ui(11), .foregroundColor: Theme.faint])
            x += width + 6
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        for (index, rect) in closeFrames.enumerated() where rect.contains(point) {
            onRemove?(index)
            return
        }
    }
    override func resetCursorRects() {
        for rect in closeFrames { addCursorRect(rect, cursor: .pointingHand) }
    }
}

/// `@` 入力時に Composer の真上に出るファイル・コンテキスト補完ポップアップ
private final class MentionPopup: NSObject {
    private struct Item {
        var title: String
        var detail: String
        var badge: String
        var color: NSColor
        var attachment: ContextAttachment
    }

    private var panel: NSPanel?
    private let list = MentionListView()
    private var items: [Item] = []
    var onPick: ((ContextAttachment) -> Void)?
    var isVisible: Bool { panel?.isVisible == true }

    func present(query: String, files: [String], above screenRect: NSRect, in window: NSWindow) {
        let builtins: [Item] = [
            Item(title: "errors", detail: L("Current diagnostics & build errors"), badge: "!", color: Theme.error, attachment: .errors),
            Item(title: "git", detail: L("Current git diff & status"), badge: "g", color: Theme.warning, attachment: .gitDiff),
            Item(title: "open", detail: L("All open editor tabs"), badge: "t", color: Theme.sky, attachment: .openTabs),
        ]
        var result: [Item] = []
        if query.isEmpty {
            result.append(contentsOf: builtins)
            for path in files.prefix(20) {
                result.append(fileItem(path))
            }
        } else {
            for b in builtins where Fuzzy.match(query, in: b.title) != nil {
                result.append(b)
            }
            let ranked = Fuzzy.rank(query, files, limit: 20) { $0 }
            for entry in ranked {
                result.append(fileItem(entry.item))
            }
        }
        items = result
        guard !items.isEmpty else { hide(); return }
        if panel == nil { buildPanel() }
        guard let panel else { return }
        list.rows = items.map { ($0.title, $0.detail, $0.badge, $0.color) }
        list.selected = 0
        let rows = min(items.count, 8)
        let height = CGFloat(rows) * MentionListView.rowHeight + 10
        let width = max(280, screenRect.width - 24)
        list.frame = NSRect(x: 0, y: 0, width: width, height: CGFloat(items.count) * MentionListView.rowHeight)
        let origin = NSPoint(x: screenRect.minX + 12, y: screenRect.maxY - 6)
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    private func fileItem(_ path: String) -> Item {
        let name = (path as NSString).lastPathComponent
        let dir = (path as NSString).deletingLastPathComponent
        let isSwift = path.hasSuffix(".swift")
        return Item(
            title: name, detail: dir,
            badge: isSwift ? "S" : "f",
            color: isSwift ? Theme.dawn : Theme.muted,
            attachment: .file(path))
    }

    private func buildPanel() {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        let surface = SurfaceView(Theme.raised)
        surface.layer?.cornerRadius = 8
        surface.layer?.borderWidth = 1
        surface.layer?.borderColor = Theme.rule.cgColor
        surface.layer?.masksToBounds = true
        let scroll = NSScrollView()
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.pin(to: surface, insets: NSEdgeInsets(top: 5, left: 0, bottom: 5, right: 0))
        list.onPick = { [weak self] index in
            guard let self, self.items.indices.contains(index) else { return }
            self.onPick?(self.items[index].attachment)
        }
        panel.contentView = surface
        self.panel = panel
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func move(_ delta: Int) { list.move(delta) }
    func accept() {
        guard items.indices.contains(list.selected) else { hide(); return }
        onPick?(items[list.selected].attachment)
    }
}

private final class MentionListView: NSView {
    static let rowHeight: CGFloat = 26
    var rows: [(String, String, String, NSColor)] = [] { didSet { needsDisplay = true } }
    var selected = 0 { didSet { needsDisplay = true } }
    var onPick: ((Int) -> Void)?
    override var isFlipped: Bool { true }

    func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        selected = max(0, min(rows.count - 1, selected + delta))
        scrollToVisible(NSRect(x: 0, y: CGFloat(selected) * Self.rowHeight, width: bounds.width, height: Self.rowHeight))
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, row) in rows.enumerated() {
            let y = CGFloat(index) * Self.rowHeight
            let rect = NSRect(x: 5, y: y, width: bounds.width - 10, height: Self.rowHeight - 1)
            if index == selected {
                Theme.sky.withAlphaComponent(0.16).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            }
            let badgeRect = NSRect(x: rect.minX + 7, y: y + 5, width: 16, height: 16)
            row.3.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: badgeRect, xRadius: 4, yRadius: 4).fill()
            let badgeAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(9.5, .bold), .foregroundColor: row.3]
            let bSize = (row.2 as NSString).size(withAttributes: badgeAttrs)
            (row.2 as NSString).draw(at: NSPoint(x: badgeRect.midX - bSize.width / 2, y: badgeRect.midY - bSize.height / 2), withAttributes: badgeAttrs)

            let titleAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12.5, .medium), .foregroundColor: Theme.text]
            let titleW = (row.0 as NSString).size(withAttributes: titleAttrs).width
            (row.0 as NSString).draw(at: NSPoint(x: rect.minX + 30, y: y + 5), withAttributes: titleAttrs)
            if !row.1.isEmpty {
                let avail = rect.width - 38 - titleW - 10
                if avail > 20 {
                    (row.1 as NSString).draw(
                        with: NSRect(x: rect.minX + 38 + titleW, y: y + 6, width: avail, height: 15),
                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                        attributes: [.font: Theme.ui(11), .foregroundColor: Theme.faint])
                }
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let index = Int(convert(event.locationInWindow, from: nil).y / Self.rowHeight)
        if rows.indices.contains(index) { onPick?(index) }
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
