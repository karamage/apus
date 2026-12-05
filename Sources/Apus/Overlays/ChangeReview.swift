import AppKit
import ApusCore

/// Claude が変えたファイルを 1 つずつ差分で見て、残すか戻すかを決める
final class ChangeReview: OverlayView {
    private let fileList = ReviewFileList()
    private let diffView = DiffTextView()
    private let diffScroll = NSScrollView()
    private let title = label(L("Changes by Claude"), font: Theme.serif(18, .medium), color: Theme.text)
    private let subtitle = label("", font: Theme.ui(12), color: Theme.muted)
    private let foldButton = FlatButton(L("Full file"), symbol: "arrow.up.and.down")
    private var showFullFile = false
    private var changes: [ProjectSnapshot.Change] = []
    private let session: AgentSession
    var onOpen: ((String) -> Void)?

    init(session: AgentSession) {
        self.session = session
        super.init(frame: .zero)
        changes = session.lastChanges
        foldButton.toolTip = L("Show the whole file instead of only the changed parts")
        foldButton.onClick = { [weak self] in
            guard let self else { return }
            self.showFullFile.toggle()
            self.foldButton.title = self.showFullFile ? L("Changes only") : L("Full file")
            self.showSelected()
        }
        let revertFile = FlatButton(L("Revert file"), symbol: "arrow.uturn.backward")
        revertFile.onClick = { [weak self] in self?.revertSelected() }
        let revertAll = FlatButton(L("Revert all"))
        revertAll.onClick = { [weak self] in self?.revertAll() }
        let open = FlatButton(L("Open file"))
        open.onClick = { [weak self] in
            guard let self, self.changes.indices.contains(self.fileList.selected) else { return }
            let path = self.changes[self.fileList.selected].path
            self.dismiss()
            self.onOpen?(path)
        }
        let done = FlatButton(L("Keep all"), symbol: "checkmark")
        done.isProminent = true
        done.keyHint = "⌘⏎"
        done.onClick = { [weak self] in self?.dismiss() }
        let buttons = NSStackView(views: [foldButton, revertAll, revertFile, open, done])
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
        subtitle.stringValue = (changes.count == 1 ? L("1 file") : L("{0} files", changes.count)) + "   +\(total.0)  −\(total.1)"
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
        let lines = LineDiff.diff(old: change.before, new: change.after)
        diffView.display(showFullFile ? lines : LineDiff.folded(lines), in: diffScroll)
    }

    override func layout() {
        super.layout()
        // 差分の行の色を、表示幅いっぱいまで伸ばす
        let width = max(diffScroll.contentSize.width, diffView.contentWidth)
        if abs(diffView.frame.width - width) > 0.5 {
            diffView.frame.size.width = width
            diffView.needsDisplay = true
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
        switch event.keyCode {
        case 53: dismiss()
        case 125:
            if !changes.isEmpty { fileList.selected = min(changes.count - 1, fileList.selected + 1) }
        case 126:
            if !changes.isEmpty { fileList.selected = max(0, fileList.selected - 1) }
        case 36 where event.modifierFlags.contains(.command), 76 where event.modifierFlags.contains(.command):
            dismiss()
        default: super.keyDown(with: event)
        }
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
