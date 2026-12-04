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

// MARK: - Command palette

struct PaletteCommand {
    var title: String
    var key: String
    var action: () -> Void
}

/// ⌘P でファイル、⇧⌘P（または > から打つ）でコマンド、: で行番号へ
final class CommandPalette: OverlayView, NSTextFieldDelegate {
    enum Mode { case files, commands }

    private let field = NSTextField()
    private let list = PaletteList()
    private let scroll = NSScrollView()
    private var listHeight: NSLayoutConstraint!
    var files: [String] = []
    var recent: [String] = []
    var commands: [PaletteCommand] = []
    var onOpenFile: ((String) -> Void)?
    var onGoToLine: ((Int) -> Void)?

    init(mode: Mode) {
        super.init(frame: .zero)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.ui(16)
        field.textColor = Theme.text
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        field.placeholderAttributedString = NSAttributedString(
            string: mode == .files ? "Go to file   ( > for commands, : for line )" : "Run a command",
            attributes: [.font: Theme.serifItalic(16), .foregroundColor: Theme.faint])
        if mode == .commands { field.stringValue = "> " }
        card.addSubview(field)
        let rule = RuleView()
        card.addSubview(rule)
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(scroll)
        list.onPick = { [weak self] index in self?.pick(index) }
        listHeight = scroll.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: 72),
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.widthAnchor.constraint(equalToConstant: 620),
            field.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            field.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            field.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            rule.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            rule.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -6),
            listHeight,
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func present(in parent: NSView) {
        super.present(in: parent)
        refresh()
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(moveDown(_:)): list.move(1); return true
        case #selector(moveUp(_:)): list.move(-1); return true
        case #selector(insertNewline(_:)): pick(list.selected); return true
        case #selector(cancelOperation(_:)): dismiss(); return true
        default: return false
        }
    }

    private func refresh() {
        let query = field.stringValue
        if query.hasPrefix(">") {
            let q = query.dropFirst().trimmingCharacters(in: .whitespaces)
            let ranked = q.isEmpty ? commands.map { ($0, FuzzyMatch(score: 0, positions: [])) } : Fuzzy.rank(q, commands) { $0.title }.map { ($0.item, $0.match) }
            list.rows = ranked.map { PaletteList.Row(title: $0.0.title, detail: "", key: $0.0.key, positions: $0.1.positions, positionsInDetail: false) }
            list.payload = ranked.map { $0.0 }
        } else if query.hasPrefix(":") {
            let number = Int(query.dropFirst().trimmingCharacters(in: .whitespaces))
            list.rows = [PaletteList.Row(title: number.map { "Go to line \($0)" } ?? "Type a line number", detail: "", key: "⏎", positions: [], positionsInDetail: false)]
            list.payload = [number as Any]
        } else {
            let source: [String]
            let ranked: [(String, FuzzyMatch)]
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                source = recent.filter { files.contains($0) } + files.filter { !recent.contains($0) }
                ranked = source.prefix(60).map { ($0, FuzzyMatch(score: 0, positions: [])) }
            } else {
                ranked = Fuzzy.rank(query, files, limit: 60) { $0 }.map { ($0.item, $0.match) }
            }
            list.rows = ranked.map { path, match in
                let name = (path as NSString).lastPathComponent
                let directory = (path as NSString).deletingLastPathComponent
                let nameStart = path.utf16.count - name.utf16.count
                let positions = match.positions.filter { $0 >= nameStart }.map { $0 - nameStart }
                return PaletteList.Row(title: name, detail: directory, key: "", positions: positions, positionsInDetail: false)
            }
            list.payload = ranked.map { $0.0 }
        }
        list.selected = 0
        let height = min(CGFloat(list.rows.count), 10) * PaletteList.rowHeight
        listHeight.constant = height
        list.frame = NSRect(x: 0, y: 0, width: 620, height: CGFloat(list.rows.count) * PaletteList.rowHeight)
        list.needsDisplay = true
    }

    private func pick(_ index: Int) {
        guard list.payload.indices.contains(index) else { return }
        let value = list.payload[index]
        dismiss()
        if let command = value as? PaletteCommand {
            command.action()
        } else if let path = value as? String {
            onOpenFile?(path)
        } else if let line = value as? Int {
            onGoToLine?(line)
        }
    }
}

final class PaletteList: NSView {
    struct Row { var title: String; var detail: String; var key: String; var positions: [Int]; var positionsInDetail: Bool }
    static let rowHeight: CGFloat = 32
    var rows: [Row] = []
    var payload: [Any] = []
    var selected = 0 { didSet { needsDisplay = true } }
    var onPick: ((Int) -> Void)?
    override var isFlipped: Bool { true }

    func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        selected = max(0, min(rows.count - 1, selected + delta))
        scrollToVisible(NSRect(x: 0, y: CGFloat(selected) * Self.rowHeight, width: bounds.width, height: Self.rowHeight))
    }

    override func draw(_ dirtyRect: NSRect) {
        let first = max(0, Int(dirtyRect.minY / Self.rowHeight))
        let last = min(rows.count, Int(dirtyRect.maxY / Self.rowHeight) + 1)
        guard first < last else { return }
        for index in first..<last {
            let row = rows[index]
            let rect = NSRect(x: 6, y: CGFloat(index) * Self.rowHeight, width: bounds.width - 12, height: Self.rowHeight)
            if index == selected {
                Theme.sky.withAlphaComponent(0.14).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            }
            let title = NSMutableAttributedString(string: row.title, attributes: [.font: Theme.ui(13.5), .foregroundColor: Theme.text])
            for p in row.positions where p < row.title.utf16.count {
                title.addAttributes([.foregroundColor: Theme.dawn, .font: Theme.ui(13.5, .semibold)], range: NSRange(location: p, length: 1))
            }
            let y = rect.minY + (Self.rowHeight - 17) / 2
            title.draw(at: NSPoint(x: rect.minX + 12, y: y))
            let titleWidth = title.size().width
            if !row.detail.isEmpty {
                let detailAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12), .foregroundColor: Theme.faint]
                (row.detail as NSString).draw(
                    with: NSRect(x: rect.minX + 12 + titleWidth + 10, y: y + 1.5, width: rect.width - titleWidth - 140, height: 16),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: detailAttrs)
            }
            if !row.key.isEmpty {
                let keyAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12), .foregroundColor: Theme.muted]
                let size = (row.key as NSString).size(withAttributes: keyAttrs)
                (row.key as NSString).draw(at: NSPoint(x: rect.maxX - size.width - 12, y: y + 1), withAttributes: keyAttrs)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = Int(point.y / Self.rowHeight)
        if rows.indices.contains(index) { onPick?(index) }
    }
}

// MARK: - Change review

/// Claude が変えたファイルを 1 つずつ差分で見て、残すか戻すかを決める
final class ChangeReview: OverlayView {
    private let fileList = ReviewFileList()
    private let diffView = DiffTextView()
    private let diffScroll = NSScrollView()
    private let title = label("Changes by Claude", font: Theme.serif(18, .medium), color: Theme.text)
    private let subtitle = label("", font: Theme.ui(12), color: Theme.muted)
    private var changes: [ProjectSnapshot.Change] = []
    private let session: AgentSession
    var onOpen: ((String) -> Void)?

    init(session: AgentSession) {
        self.session = session
        super.init(frame: .zero)
        changes = session.lastChanges
        let revertFile = FlatButton("Revert file", symbol: "arrow.uturn.backward")
        revertFile.onClick = { [weak self] in self?.revertSelected() }
        let revertAll = FlatButton("Revert all")
        revertAll.onClick = { [weak self] in self?.revertAll() }
        let open = FlatButton("Open file")
        open.onClick = { [weak self] in
            guard let self, self.changes.indices.contains(self.fileList.selected) else { return }
            let path = self.changes[self.fileList.selected].path
            self.dismiss()
            self.onOpen?(path)
        }
        let done = FlatButton("Keep all", symbol: "checkmark")
        done.isProminent = true
        done.onClick = { [weak self] in self?.dismiss() }
        let buttons = NSStackView(views: [revertAll, revertFile, open, done])
        buttons.spacing = 6
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let header = NSStackView(views: [title, subtitle])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 2
        header.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(header)
        card.addSubview(buttons)
        let rule = RuleView()
        card.addSubview(rule)
        fileList.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(fileList)
        let split = RuleView()
        card.addSubview(split)
        diffScroll.documentView = diffView
        diffScroll.drawsBackground = true
        diffScroll.backgroundColor = Theme.ink
        diffScroll.hasVerticalScroller = true
        diffScroll.hasHorizontalScroller = true
        diffScroll.autohidesScrollers = true
        diffScroll.scrollerStyle = .overlay
        diffScroll.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(diffScroll)
        card.layer?.masksToBounds = false
        diffScroll.wantsLayer = true
        diffScroll.layer?.cornerRadius = 0

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: 48),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -40),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 56),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -56),
            header.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            header.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            buttons.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            buttons.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            rule.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 14),
            rule.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1),
            fileList.topAnchor.constraint(equalTo: rule.bottomAnchor),
            fileList.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            fileList.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
            fileList.widthAnchor.constraint(equalToConstant: 250),
            split.topAnchor.constraint(equalTo: rule.bottomAnchor),
            split.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: fileList.trailingAnchor),
            split.widthAnchor.constraint(equalToConstant: 1),
            diffScroll.topAnchor.constraint(equalTo: rule.bottomAnchor),
            diffScroll.leadingAnchor.constraint(equalTo: split.trailingAnchor),
            diffScroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -1),
            diffScroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
        ])
        fileList.onSelect = { [weak self] _ in self?.showSelected() }
        reload()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func reload() {
        changes = session.lastChanges
        fileList.entries = changes.map { change in
            let stats = LineDiff.stats(LineDiff.diff(old: change.before, new: change.after))
            return ReviewFileList.Entry(path: change.path, kind: change.kind, added: stats.added, removed: stats.removed)
        }
        let total = fileList.entries.reduce((0, 0)) { ($0.0 + $1.added, $0.1 + $1.removed) }
        subtitle.stringValue = "\(changes.count) file\(changes.count == 1 ? "" : "s")   +\(total.0)  −\(total.1)"
        fileList.selected = min(fileList.selected, max(0, changes.count - 1))
        if changes.isEmpty {
            dismiss()
            return
        }
        showSelected()
    }

    private func showSelected() {
        guard changes.indices.contains(fileList.selected) else { return }
        let change = changes[fileList.selected]
        diffView.lines = LineDiff.diff(old: change.before, new: change.after)
        diffView.frame = NSRect(x: 0, y: 0, width: max(diffScroll.contentSize.width, diffView.contentWidth), height: max(diffScroll.contentSize.height, CGFloat(diffView.lines.count) * DiffTextView.rowHeight + 24))
        diffView.needsDisplay = true
        // 最初の変更行まで送る
        if let first = diffView.lines.firstIndex(where: { $0.kind != .same }) {
            let y = max(0, CGFloat(first) * DiffTextView.rowHeight - 80)
            diffScroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            diffScroll.reflectScrolledClipView(diffScroll.contentView)
        }
    }

    override func layout() {
        super.layout()
        // 差分の行の色を、表示幅いっぱいまで伸ばす
        let width = max(diffScroll.contentSize.width, diffView.contentWidth)
        if abs(diffView.frame.width - width) > 0.5 {
            diffView.frame.size.width = width
        }
    }

    private func revertSelected() {
        guard changes.indices.contains(fileList.selected) else { return }
        try? session.revert(changes[fileList.selected])
        reload()
    }

    private func revertAll() {
        for change in changes { try? session.revert(change) }
        reload()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { dismiss() } else { super.keyDown(with: event) }
    }
    override var acceptsFirstResponder: Bool { true }
}

final class ReviewFileList: NSView {
    struct Entry { var path: String; var kind: ProjectSnapshot.Change.Kind; var added: Int; var removed: Int }
    var entries: [Entry] = [] { didSet { needsDisplay = true } }
    var selected = 0 { didSet { needsDisplay = true; onSelect?(selected) } }
    var onSelect: ((Int) -> Void)?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        for (index, entry) in entries.enumerated() {
            let rect = NSRect(x: 8, y: 8 + CGFloat(index) * 46, width: bounds.width - 16, height: 42)
            if index == selected {
                Theme.sky.withAlphaComponent(0.13).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            }
            let name = (entry.path as NSString).lastPathComponent
            let dir = (entry.path as NSString).deletingLastPathComponent
            let color: NSColor = entry.kind == .added ? Theme.ok : entry.kind == .deleted ? Theme.error : Theme.text
            (name as NSString).draw(
                with: NSRect(x: rect.minX + 12, y: rect.minY + 6, width: rect.width - 90, height: 17),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: Theme.ui(13, .medium), .foregroundColor: color])
            (dir.isEmpty ? "/" : dir as NSString).draw(
                with: NSRect(x: rect.minX + 12, y: rect.minY + 23, width: rect.width - 24, height: 15),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: Theme.ui(11), .foregroundColor: Theme.faint])
            let stats = NSMutableAttributedString(string: "+\(entry.added) ", attributes: [.font: Theme.mono(10.5, .medium), .foregroundColor: Theme.ok])
            stats.append(NSAttributedString(string: "−\(entry.removed)", attributes: [.font: Theme.mono(10.5, .medium), .foregroundColor: Theme.error]))
            stats.draw(at: NSPoint(x: rect.maxX - stats.size().width - 10, y: rect.minY + 7))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = Int((point.y - 8) / 46)
        if entries.indices.contains(index) { selected = index }
    }
}

/// 差分の本文。見えている行だけを描くので、長いファイルでも重くならない
final class DiffTextView: NSView {
    static let rowHeight: CGFloat = 19
    var lines: [DiffLine] = []
    override var isFlipped: Bool { true }

    var contentWidth: CGFloat {
        let longest = lines.max { $0.text.count < $1.text.count }?.text ?? ""
        return (longest as NSString).size(withAttributes: [.font: Theme.mono(12)]).width + 140
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.ink.setFill()
        dirtyRect.fill()
        let first = max(0, Int((dirtyRect.minY - 12) / Self.rowHeight))
        let last = min(lines.count, Int((dirtyRect.maxY - 12) / Self.rowHeight) + 1)
        guard first < last else { return }
        let numberAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(10.5), .foregroundColor: Theme.faint]
        let lexer = SwiftLexer()
        for index in first..<last {
            let line = lines[index]
            let y = 12 + CGFloat(index) * Self.rowHeight
            let row = NSRect(x: 0, y: y, width: bounds.width, height: Self.rowHeight)
            switch line.kind {
            case .added:
                Theme.ok.withAlphaComponent(0.09).setFill()
                row.fill()
                Theme.ok.withAlphaComponent(0.7).setFill()
                NSRect(x: 0, y: y, width: 2, height: Self.rowHeight).fill()
            case .removed:
                Theme.error.withAlphaComponent(0.08).setFill()
                row.fill()
                Theme.error.withAlphaComponent(0.6).setFill()
                NSRect(x: 0, y: y, width: 2, height: Self.rowHeight).fill()
            case .same: break
            }
            let old = line.oldNumber.map(String.init) ?? ""
            let new = line.newNumber.map(String.init) ?? ""
            (old as NSString).draw(at: NSPoint(x: 44 - (old as NSString).size(withAttributes: numberAttrs).width, y: y + 3), withAttributes: numberAttrs)
            (new as NSString).draw(at: NSPoint(x: 86 - (new as NSString).size(withAttributes: numberAttrs).width, y: y + 3), withAttributes: numberAttrs)
            let sign = line.kind == .added ? "+" : line.kind == .removed ? "−" : " "
            (sign as NSString).draw(at: NSPoint(x: 98, y: y + 2), withAttributes: [.font: Theme.mono(12), .foregroundColor: line.kind == .added ? Theme.ok : Theme.error])
            let text = NSMutableAttributedString(string: line.text, attributes: [.font: Theme.mono(12), .foregroundColor: Theme.text])
            for token in lexer.tokenize(line.text) where token.kind != .plain {
                text.addAttribute(.foregroundColor, value: Theme.color(for: token.kind), range: NSRange(location: token.location, length: token.length))
            }
            if line.kind == .same { text.addAttribute(.foregroundColor, value: Theme.muted, range: NSRange(location: 0, length: text.length)) }
            text.draw(at: NSPoint(x: 114, y: y + 2))
        }
    }
}

// MARK: - Inline AI prompt (⌘K)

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
            string: "Tell Claude how to change the selection", attributes: [.font: Theme.serifItalic(14), .foregroundColor: Theme.faint])
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        addSubview(status)
        status.stringValue = "⏎ rewrite   esc cancel"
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
        status.stringValue = working ? "Rewriting…   esc cancel" : "⏎ rewrite   esc cancel"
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

// MARK: - Welcome

/// フォルダを開く前の画面。左に名前と次の一歩、右にアマツバメの飛跡を一度だけ描く
final class WelcomeView: NSView {
    var onOpenFolder: (() -> Void)?
    var onNewPackage: (() -> Void)?
    var onOpenRecent: ((URL) -> Void)?
    var recents: [URL] = [] { didSet { rebuildRecents() } }
    var toolchain: [(String, Bool, String)] = [] { didSet { rebuildToolchain() } }
    private let recentStack = NSStackView()
    private let toolchainLabel = NSTextField(labelWithString: "")
    private let flight = CAShapeLayer()
    private let flightGlow = CAShapeLayer()
    private let flightHalo = CAShapeLayer()
    private let sky = CAGradientLayer()
    private var drewFlight = false
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.ink.cgColor
        // 背景のにじみは CAGradientLayer で描く。draw(_:) で描くと全面ぶんのビットマップを抱えることになる
        sky.colors = [Theme.hex(0x2A2A3A).cgColor, Theme.hex(0x1A2238).cgColor, Theme.ink.cgColor]
        sky.locations = [0, 0.25, 1]
        layer?.addSublayer(sky)

        for shape in [flightHalo, flightGlow, flight] {
            shape.fillColor = nil
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
        flight.strokeColor = Theme.dawn.withAlphaComponent(0.85).cgColor
        flight.lineWidth = 1.4
        // 光のにじみは影ではなく、太さの違う半透明の線を重ねて作る（影はオフスクリーン描画でメモリを食う）
        flightGlow.strokeColor = Theme.dawn.withAlphaComponent(0.16).cgColor
        flightGlow.lineWidth = 7
        flightHalo.strokeColor = Theme.dawn.withAlphaComponent(0.05).cgColor
        flightHalo.lineWidth = 22

        let name = label("Apus", font: Theme.serif(84, .regular), color: Theme.text)
        let kern = NSMutableAttributedString(string: "Apus", attributes: [.font: Theme.serif(84, .regular), .foregroundColor: Theme.text, .kern: -2.5])
        name.attributedStringValue = kern
        let tagline = label("Swift, without the weight.", font: Theme.serifItalic(24), color: Theme.muted)

        let open = FlatButton("Open Folder…", symbol: "folder")
        open.keyHint = "⌘O"
        open.labelFont = Theme.ui(13.5, .medium)
        open.tint = Theme.text
        open.onClick = { [weak self] in self?.onOpenFolder?() }
        let new = FlatButton("New Swift Package…", symbol: "shippingbox")
        new.keyHint = "⇧⌘N"
        new.labelFont = Theme.ui(13.5, .medium)
        new.tint = Theme.text
        new.onClick = { [weak self] in self?.onNewPackage?() }
        let actions = NSStackView(views: [open, new])
        actions.orientation = .vertical
        actions.alignment = .leading
        actions.spacing = 2

        let recentTitle = label("Recent", font: Theme.ui(12, .semibold), color: Theme.faint)
        recentStack.orientation = .vertical
        recentStack.alignment = .leading
        recentStack.spacing = 0

        let column = NSStackView(views: [name, tagline, actions, recentTitle, recentStack])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 0
        column.setCustomSpacing(4, after: name)
        column.setCustomSpacing(44, after: tagline)
        column.setCustomSpacing(36, after: actions)
        column.setCustomSpacing(8, after: recentTitle)
        column.translatesAutoresizingMaskIntoConstraints = false
        // ボタンの面の左端ではなく、文字の頭を見出しと揃える
        actions.setHuggingPriority(.required, for: .horizontal)
        addSubview(column)

        toolchainLabel.translatesAutoresizingMaskIntoConstraints = false
        toolchainLabel.maximumNumberOfLines = 1
        addSubview(toolchainLabel)

        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 96),
            column.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -20),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            actions.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: -8),
            recentStack.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: -8),
            toolchainLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 96),
            toolchainLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -32),
            toolchainLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -32),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    private func rebuildRecents() {
        recentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if recents.isEmpty {
            let none = label("Folders you open appear here.", font: Theme.ui(12.5), color: Theme.faint)
            let wrapper = NSView()
            wrapper.translatesAutoresizingMaskIntoConstraints = false
            wrapper.addSubview(none)
            NSLayoutConstraint.activate([
                none.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 8),
                none.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 4),
                none.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -4),
                none.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            ])
            recentStack.addArrangedSubview(wrapper)
            return
        }
        for url in recents.prefix(6) {
            let button = RecentRow(url: url)
            button.onClick = { [weak self] in self?.onOpenRecent?(url) }
            recentStack.addArrangedSubview(button)
        }
    }

    private func rebuildToolchain() {
        let text = NSMutableAttributedString()
        for (index, entry) in toolchain.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: "      ", attributes: [.font: Theme.ui(11.5)])) }
            text.append(NSAttributedString(string: "● ", attributes: [.font: Theme.ui(8), .foregroundColor: entry.1 ? Theme.ok : Theme.faint, .baselineOffset: 1.5]))
            text.append(NSAttributedString(string: entry.0, attributes: [.font: Theme.ui(11.5, .medium), .foregroundColor: Theme.muted]))
            if !entry.2.isEmpty {
                text.append(NSAttributedString(string: " " + entry.2, attributes: [.font: Theme.ui(11.5), .foregroundColor: Theme.faint]))
            }
        }
        toolchainLabel.attributedStringValue = text
    }

    override func layout() {
        super.layout()
        // 右下の地平から昇り、二度旋回して左上へ抜ける一本の線
        let w = bounds.width
        let h = bounds.height
        let path = CGMutablePath()
        // 右下の外から低く入り、大きく弧を描いて一度だけ旋回し、上端の地平線へ抜ける
        path.move(to: CGPoint(x: w * 1.02, y: h * 0.80))
        path.addCurve(to: CGPoint(x: w * 0.70, y: h * 0.58), control1: CGPoint(x: w * 0.90, y: h * 0.80), control2: CGPoint(x: w * 0.76, y: h * 0.70))
        path.addCurve(to: CGPoint(x: w * 0.80, y: h * 0.40), control1: CGPoint(x: w * 0.64, y: h * 0.46), control2: CGPoint(x: w * 0.74, y: h * 0.36))
        path.addCurve(to: CGPoint(x: w * 0.77, y: h * 0.52), control1: CGPoint(x: w * 0.86, y: h * 0.44), control2: CGPoint(x: w * 0.84, y: h * 0.54))
        path.addCurve(to: CGPoint(x: w * 0.58, y: -h * 0.01), control1: CGPoint(x: w * 0.68, y: h * 0.50), control2: CGPoint(x: w * 0.60, y: h * 0.20))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for shape in [flight, flightGlow, flightHalo] {
            shape.frame = bounds
            shape.path = path
        }
        sky.frame = bounds
        CATransaction.commit()
        if !drewFlight, w > 0 {
            drewFlight = true
            drawFlight()
        }
    }

    private func drawFlight() {
        guard !Theme.reduceMotion else { return }
        for shape in [flight, flightGlow, flightHalo] {
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.toValue = 1
            draw.duration = 2.2
            draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0.05, 0.2, 1)
            shape.add(draw, forKey: "draw")
        }
    }

}

final class RecentRow: NSControl {
    let url: URL
    var onClick: (() -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }
    init(url: URL) {
        self.url = url
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        widthAnchor.constraint(equalToConstant: 460).isActive = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        setAccessibilityRole(.button)
        setAccessibilityLabel("Open \(url.lastPathComponent)")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        if hovering {
            Theme.hover.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        let name = url.lastPathComponent as NSString
        let nameAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(13.5), .foregroundColor: hovering ? Theme.dawn : Theme.text]
        name.draw(at: NSPoint(x: 8, y: 6), withAttributes: nameAttrs)
        let path = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath as NSString
        let x = 8 + name.size(withAttributes: nameAttrs).width + 12
        path.draw(with: NSRect(x: x, y: 8, width: bounds.width - x - 8, height: 16), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: Theme.ui(12), .foregroundColor: Theme.faint])
    }
}
