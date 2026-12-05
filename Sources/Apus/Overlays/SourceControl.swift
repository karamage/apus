import AppKit
import ApusCore

/// git の変更を一覧し、差分を見ながらステージ、破棄、コミット、push / pull をする
final class SourceControl: OverlayView, NSTextFieldDelegate {
    private let workspace: Workspace
    private let repository: GitRepository
    private let list = GitFileList()
    private let listScroll = NSScrollView()
    private let diffView = DiffTextView()
    private let diffScroll = NSScrollView()
    private let title = label(L("Source Control"), font: Theme.serif(18, .medium), color: Theme.text)
    private let subtitle = label("", font: Theme.ui(12), color: Theme.muted)
    private let pathLabel = label("", font: Theme.ui(12, .medium), color: Theme.text)
    private let statsLabel = label("", font: Theme.mono(11, .medium), color: Theme.muted)
    private let message = label("", font: Theme.ui(11), color: Theme.muted)
    private let commitField = NSTextField()
    private let commitButton = FlatButton(L("Commit"), symbol: "checkmark")
    private let branchButton = FlatButton("", symbol: "arrow.triangle.branch")
    private let stageButton = FlatButton(L("Stage"), symbol: "plus")
    private let discardButton = FlatButton(L("Discard"), symbol: "arrow.uturn.backward")
    private let foldButton = FlatButton(L("Full file"), symbol: "arrow.up.and.down")
    private var showFullFile = false
    private var busy = false
    private var diffToken = 0
    var onOpen: ((String) -> Void)?

    init(workspace: Workspace, repository: GitRepository) {
        self.workspace = workspace
        self.repository = repository
        super.init(frame: .zero)

        branchButton.tint = Theme.text
        branchButton.onClick = { [weak self] in self?.showBranchMenu() }
        let pull = FlatButton(L("Pull"), symbol: "arrow.down")
        pull.onClick = { [weak self] in self?.perform(L("Pulling…")) { try $0.pull() } }
        let push = FlatButton(L("Push"), symbol: "arrow.up")
        push.onClick = { [weak self] in
            guard let self else { return }
            // 上流が無いブランチは origin に同じ名前で作る
            let branch = self.workspace.git.upstream == nil ? self.workspace.git.branch : nil
            self.perform(L("Pushing…")) { try $0.push(setUpstream: branch) }
        }
        let close = FlatButton("", symbol: "xmark")
        close.toolTip = L("Close (Esc)")
        close.onClick = { [weak self] in self?.dismiss() }
        let buttons = NSStackView(views: [pull, push, close])
        buttons.spacing = 6
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let titleRow = NSStackView(views: [title, branchButton])
        titleRow.spacing = 10
        let header = NSStackView(views: [titleRow, subtitle])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 0
        header.translatesAutoresizingMaskIntoConstraints = false

        listScroll.documentView = list
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.scrollerStyle = .overlay
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        list.onSelect = { [weak self] in self?.showSelected() }
        list.onToggle = { [weak self] in self?.toggleStage() }

        commitField.isBordered = false
        commitField.drawsBackground = true
        commitField.backgroundColor = Theme.ink
        commitField.focusRingType = .none
        commitField.font = Theme.ui(13)
        commitField.textColor = Theme.text
        commitField.delegate = self
        commitField.wantsLayer = true
        commitField.layer?.cornerRadius = 6
        commitField.placeholderAttributedString = NSAttributedString(
            string: L("Commit message"), attributes: [.font: Theme.serifItalic(13), .foregroundColor: Theme.faint])
        commitField.translatesAutoresizingMaskIntoConstraints = false
        commitButton.isProminent = true
        commitButton.onClick = { [weak self] in self?.commit() }
        message.lineBreakMode = .byTruncatingTail
        message.maximumNumberOfLines = 2
        message.translatesAutoresizingMaskIntoConstraints = false
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        stageButton.onClick = { [weak self] in self?.toggleStage() }
        discardButton.onClick = { [weak self] in self?.discardSelected() }
        foldButton.toolTip = L("Show the whole file instead of only the changed parts")
        foldButton.onClick = { [weak self] in
            guard let self else { return }
            self.showFullFile.toggle()
            self.foldButton.title = self.showFullFile ? L("Changes only") : L("Full file")
            self.showSelected()
        }
        let open = FlatButton(L("Open file"))
        open.onClick = { [weak self] in
            guard let self, let entry = self.list.selectedEntry else { return }
            self.dismiss()
            self.onOpen?(entry.file.path)
        }
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let fileButtons = NSStackView(views: [foldButton, discardButton, stageButton, open])
        fileButtons.spacing = 4
        fileButtons.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        statsLabel.translatesAutoresizingMaskIntoConstraints = false

        diffScroll.documentView = diffView
        diffScroll.drawsBackground = true
        diffScroll.backgroundColor = Theme.ink
        diffScroll.hasVerticalScroller = true
        diffScroll.hasHorizontalScroller = true
        diffScroll.autohidesScrollers = true
        diffScroll.scrollerStyle = .overlay
        diffScroll.translatesAutoresizingMaskIntoConstraints = false

        let topRule = RuleView()
        let split = RuleView()
        let commitRule = RuleView()
        let fileRule = RuleView()
        for view in [header, buttons, topRule, listScroll, commitRule, commitField, commitButton, message, split,
                     pathLabel, statsLabel, fileButtons, fileRule, diffScroll] as [NSView] {
            card.addSubview(view)
        }

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: 48),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -40),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 56),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -56),
            header.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            buttons.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            buttons.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            topRule.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            topRule.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            topRule.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            topRule.heightAnchor.constraint(equalToConstant: 1),

            // 左: 変更の一覧とコミット
            listScroll.topAnchor.constraint(equalTo: topRule.bottomAnchor),
            listScroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            listScroll.widthAnchor.constraint(equalToConstant: 290),
            listScroll.bottomAnchor.constraint(equalTo: commitRule.topAnchor),
            commitRule.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            commitRule.trailingAnchor.constraint(equalTo: listScroll.trailingAnchor),
            commitRule.heightAnchor.constraint(equalToConstant: 1),
            commitField.topAnchor.constraint(equalTo: commitRule.bottomAnchor, constant: 12),
            commitField.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            commitField.trailingAnchor.constraint(equalTo: listScroll.trailingAnchor, constant: -14),
            commitField.heightAnchor.constraint(equalToConstant: 24),
            commitButton.topAnchor.constraint(equalTo: commitField.bottomAnchor, constant: 8),
            commitButton.trailingAnchor.constraint(equalTo: commitField.trailingAnchor),
            message.centerYAnchor.constraint(equalTo: commitButton.centerYAnchor),
            message.leadingAnchor.constraint(equalTo: commitField.leadingAnchor, constant: 2),
            message.trailingAnchor.constraint(lessThanOrEqualTo: commitButton.leadingAnchor, constant: -8),
            commitButton.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),

            split.topAnchor.constraint(equalTo: topRule.bottomAnchor),
            split.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: listScroll.trailingAnchor),
            split.widthAnchor.constraint(equalToConstant: 1),

            // 右: 選んだファイルの差分
            fileButtons.topAnchor.constraint(equalTo: topRule.bottomAnchor, constant: 6),
            fileButtons.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            pathLabel.centerYAnchor.constraint(equalTo: fileButtons.centerYAnchor),
            pathLabel.leadingAnchor.constraint(equalTo: split.trailingAnchor, constant: 16),
            statsLabel.centerYAnchor.constraint(equalTo: fileButtons.centerYAnchor),
            statsLabel.leadingAnchor.constraint(equalTo: pathLabel.trailingAnchor, constant: 10),
            statsLabel.trailingAnchor.constraint(lessThanOrEqualTo: fileButtons.leadingAnchor, constant: -10),
            fileRule.topAnchor.constraint(equalTo: fileButtons.bottomAnchor, constant: 6),
            fileRule.leadingAnchor.constraint(equalTo: split.trailingAnchor),
            fileRule.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            fileRule.heightAnchor.constraint(equalToConstant: 1),
            diffScroll.topAnchor.constraint(equalTo: fileRule.bottomAnchor),
            diffScroll.leadingAnchor.constraint(equalTo: split.trailingAnchor),
            diffScroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -1),
            diffScroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
        ])
        reload()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: State

    /// workspace.git を読み直す。選んでいたファイルはなるべく選んだままにする
    func reload() {
        let git = workspace.git
        branchButton.title = git.branch ?? L("detached HEAD")
        var parts: [String] = []
        if let upstream = git.upstream { parts.append(upstream) }
        if git.ahead > 0 { parts.append("↑\(git.ahead)") }
        if git.behind > 0 { parts.append("↓\(git.behind)") }
        parts.append(git.files.isEmpty ? L("No changes") : git.files.count == 1 ? L("1 changed file") : L("{0} changed files", git.files.count))
        subtitle.stringValue = parts.joined(separator: "   ")
        let previous = list.selectedEntry.map { ($0.file.path, $0.staged) }
        list.set(staged: git.staged, unstaged: git.unstaged)
        if let previous, let index = list.entries.firstIndex(where: { $0.file.path == previous.0 && $0.staged == previous.1 }) {
            list.selected = index
        } else if let previous, let index = list.entries.firstIndex(where: { $0.file.path == previous.0 }) {
            list.selected = index
        } else {
            list.selected = min(list.selected, list.entries.count - 1)
            if list.selected < 0 { list.selected = list.entries.isEmpty ? -1 : 0 }
        }
        layoutList()
        commitButton.title = git.staged.isEmpty ? L("Commit All") : L("Commit")
        commitButton.isEnabled = !git.files.isEmpty
        commitButton.needsDisplay = true
        showSelected()
    }

    /// path のファイルを選ぶ。ステージしていない側を優先する
    @discardableResult
    func select(path: String) -> Bool {
        guard let index = list.entries.firstIndex(where: { $0.file.path == path && !$0.staged })
            ?? list.entries.firstIndex(where: { $0.file.path == path })
        else { return false }
        list.selected = index
        list.scrollToVisible(list.rowRect(index))
        return true
    }

    private func layoutList() {
        list.frame = NSRect(x: 0, y: 0, width: listScroll.contentSize.width, height: max(listScroll.contentSize.height, list.contentHeight))
        list.needsDisplay = true
    }

    override func layout() {
        super.layout()
        layoutList()
        let width = max(diffScroll.contentSize.width, diffView.contentWidth)
        if abs(diffView.frame.width - width) > 0.5 { diffView.frame.size.width = width }
    }

    private func showSelected() {
        guard let entry = list.selectedEntry else {
            pathLabel.stringValue = ""
            statsLabel.stringValue = ""
            stageButton.isHidden = true
            discardButton.isHidden = true
            diffView.display([], in: diffScroll)
            return
        }
        pathLabel.stringValue = entry.file.originalPath.map { $0 + "  →  " + entry.file.path } ?? entry.file.path
        stageButton.isHidden = false
        stageButton.title = entry.staged ? L("Unstage") : L("Stage")
        stageButton.symbol = entry.staged ? "minus" : "plus"
        discardButton.isHidden = entry.staged
        diffToken += 1
        let token = diffToken
        let repository = repository
        let full = showFullFile
        DispatchQueue.global(qos: .userInitiated).async {
            let texts = repository.diffTexts(for: entry.file, staged: entry.staged)
            let binary = texts.old.contains("\0") || texts.new.contains("\0")
            let lines = binary ? [] : LineDiff.diff(old: texts.old, new: texts.new)
            let stats = LineDiff.stats(lines)
            let shown = full ? lines : LineDiff.folded(lines)
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.diffToken else { return }
                self.statsLabel.attributedStringValue = binary
                    ? NSAttributedString(string: L("Binary file"), attributes: [.font: Theme.ui(11), .foregroundColor: Theme.faint])
                    : Self.statsText(stats)
                self.diffView.display(shown, in: self.diffScroll)
            }
        }
    }

    private static func statsText(_ stats: (added: Int, removed: Int)) -> NSAttributedString {
        let text = NSMutableAttributedString(string: "+\(stats.added) ", attributes: [.font: Theme.mono(11, .medium), .foregroundColor: Theme.ok])
        text.append(NSAttributedString(string: "−\(stats.removed)", attributes: [.font: Theme.mono(11, .medium), .foregroundColor: Theme.error]))
        return text
    }

    // MARK: Actions

    /// git の操作を裏で走らせ、終わったら状態を読み直す。失敗したら git の言葉をそのまま出す
    private func perform(_ progress: String, then: (() -> Void)? = nil, _ work: @escaping @Sendable (GitRepository) throws -> Void) {
        guard !busy else { return }
        busy = true
        show(progress)
        let repository = repository
        DispatchQueue.global(qos: .userInitiated).async {
            var failure: String?
            do { try work(repository) } catch { failure = error.localizedDescription }
            let error = failure
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                if let error {
                    self.show(error, isError: true)
                } else {
                    self.show("")
                    then?()
                }
                self.workspace.refreshGit()
            }
        }
    }

    private func show(_ text: String, isError: Bool = false) {
        message.stringValue = text
        message.textColor = isError ? Theme.error : Theme.muted
        message.toolTip = text.isEmpty ? nil : text
    }

    private func toggleStage() {
        guard let entry = list.selectedEntry else { return }
        let paths = [entry.file.originalPath, entry.file.path].compactMap { $0 }
        if entry.staged {
            perform("") { try $0.unstage(paths) }
        } else {
            perform("") { try $0.stage(paths) }
        }
    }

    private func discardSelected() {
        guard let entry = list.selectedEntry, !entry.staged, let window else { return }
        let alert = NSAlert()
        alert.messageText = entry.file.isUntracked ? L("Delete {0}?", entry.file.path) : L("Discard changes to {0}?", entry.file.path)
        alert.informativeText = L("This cannot be undone.")
        alert.addButton(withTitle: entry.file.isUntracked ? L("Delete") : L("Discard"))
        alert.addButton(withTitle: L("Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            let file = entry.file
            self?.perform("") { try $0.discard(file) }
        }
    }

    private func commit() {
        let text = commitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !workspace.git.files.isEmpty else { return }
        guard !text.isEmpty else {
            show(L("Write a commit message first."), isError: true)
            window?.makeFirstResponder(commitField)
            return
        }
        // 何もステージしていなければ、すべての変更をまとめてコミットする
        let all = workspace.git.staged.isEmpty
        perform(L("Committing…"), then: { [weak self] in
            self?.commitField.stringValue = ""
            self?.show(L("Committed."))
        }) { repository in
            if all { try repository.stageAll() }
            try repository.commit(message: text)
        }
    }

    private func showBranchMenu() {
        let menu = NSMenu()
        let current = workspace.git.branch
        for branch in repository.localBranches() {
            let item = NSMenuItem(title: branch, action: #selector(switchBranch(_:)), keyEquivalent: "")
            item.target = self
            item.state = branch == current ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let create = NSMenuItem(title: L("New Branch…"), action: #selector(newBranch(_:)), keyEquivalent: "")
        create.target = self
        menu.addItem(create)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: branchButton.bounds.height + 4), in: branchButton)
    }

    @objc private func switchBranch(_ sender: NSMenuItem) {
        let branch = sender.title
        guard branch != workspace.git.branch else { return }
        perform(L("Switching to {0}…", branch)) { try $0.checkout(branch) }
    }

    @objc private func newBranch(_ sender: Any?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = L("New Branch")
        alert.informativeText = L("Create a branch from the current commit and switch to it.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: L("Create"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            let name = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard response == .alertFirstButtonReturn, !name.isEmpty else { return }
            self?.perform(L("Switching to {0}…", name)) { try $0.createBranch(name) }
        }
    }

    // MARK: Keys

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            commit()
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: dismiss()
        case 125: list.move(by: 1)
        case 126: list.move(by: -1)
        case 49: toggleStage()  // スペースでステージの切り替え
        case 36: if let entry = list.selectedEntry { dismiss(); onOpen?(entry.file.path) }
        default: super.keyDown(with: event)
        }
    }
    override var acceptsFirstResponder: Bool { true }
}

/// 変更の一覧。「ステージ済み」と「変更」の二つの見出しの下にファイルを並べる
final class GitFileList: NSView {
    struct Entry { var file: GitFileStatus; var staged: Bool }
    private enum Row { case header(String, Int), file(Int) }
    private(set) var entries: [Entry] = []
    private var rows: [Row] = []
    var selected = -1 { didSet { needsDisplay = true; if oldValue != selected { onSelect?() } } }
    var onSelect: (() -> Void)?
    /// 行をダブルクリックしたとき
    var onToggle: (() -> Void)?
    override var isFlipped: Bool { true }
    private static let fileHeight: CGFloat = 30
    private static let headerHeight: CGFloat = 28

    var selectedEntry: Entry? { entries.indices.contains(selected) ? entries[selected] : nil }

    func set(staged: [GitFileStatus], unstaged: [GitFileStatus]) {
        entries = staged.map { Entry(file: $0, staged: true) } + unstaged.map { Entry(file: $0, staged: false) }
        rows = []
        if !staged.isEmpty {
            rows.append(.header(L("Staged Changes"), staged.count))
            rows += staged.indices.map { .file($0) }
        }
        if !unstaged.isEmpty {
            rows.append(.header(L("Changes"), unstaged.count))
            rows += unstaged.indices.map { .file(staged.count + $0) }
        }
        needsDisplay = true
    }

    var contentHeight: CGFloat { rows.reduce(8) { $0 + height(of: $1) } + 8 }

    private func height(of row: Row) -> CGFloat {
        if case .header = row { return Self.headerHeight }
        return Self.fileHeight
    }

    func rowRect(_ entryIndex: Int) -> NSRect {
        var y: CGFloat = 8
        for row in rows {
            if case .file(let index) = row, index == entryIndex {
                return NSRect(x: 0, y: y, width: bounds.width, height: Self.fileHeight)
            }
            y += height(of: row)
        }
        return .zero
    }

    func move(by delta: Int) {
        guard !entries.isEmpty else { return }
        selected = max(0, min(entries.count - 1, selected + delta))
        scrollToVisible(rowRect(selected))
    }

    override func draw(_ dirtyRect: NSRect) {
        var y: CGFloat = 8
        if rows.isEmpty {
            (L("Nothing to commit. The working tree is clean.") as NSString).draw(
                with: NSRect(x: 18, y: 18, width: bounds.width - 36, height: 40), options: [.usesLineFragmentOrigin],
                attributes: [.font: Theme.serifItalic(13), .foregroundColor: Theme.faint])
            return
        }
        for row in rows {
            switch row {
            case .header(let title, let count):
                let attrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(11, .semibold), .foregroundColor: Theme.muted]
                (title.uppercased() as NSString).draw(at: NSPoint(x: 18, y: y + 10), withAttributes: attrs)
                let number = "\(count)" as NSString
                let size = number.size(withAttributes: attrs)
                number.draw(at: NSPoint(x: bounds.width - 18 - size.width, y: y + 10), withAttributes: attrs)
                y += Self.headerHeight
            case .file(let index):
                drawFile(entries[index], selected: index == selected, in: NSRect(x: 8, y: y, width: bounds.width - 16, height: Self.fileHeight - 2))
                y += Self.fileHeight
            }
        }
    }

    private func drawFile(_ entry: Entry, selected: Bool, in rect: NSRect) {
        if selected {
            Theme.sky.withAlphaComponent(0.13).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        }
        let change = entry.staged ? Self.change(for: entry.file.index) : entry.file.change
        let color = Self.color(for: change)
        let letter = String(change.rawValue == "?" ? "U" : change.rawValue) as NSString
        letter.draw(at: NSPoint(x: rect.maxX - 22, y: rect.minY + 7), withAttributes: [.font: Theme.mono(11, .semibold), .foregroundColor: color])
        let name = (entry.file.path as NSString).lastPathComponent
        let dir = (entry.file.path as NSString).deletingLastPathComponent
        let nameAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(13), .foregroundColor: change == .deleted ? Theme.muted : Theme.text]
        let nameWidth = min((name as NSString).size(withAttributes: nameAttrs).width, rect.width - 44)
        (name as NSString).draw(
            with: NSRect(x: rect.minX + 10, y: rect.minY + 6, width: nameWidth + 2, height: 17),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: nameAttrs)
        // 幅 0 の矩形は制限なしで描かれてしまうので、入りきらないときはディレクトリを出さない
        let dirWidth = rect.width - nameWidth - 60
        if !dir.isEmpty, dirWidth > 24 {
            (dir as NSString).draw(
                with: NSRect(x: rect.minX + 18 + nameWidth, y: rect.minY + 8, width: dirWidth, height: 15),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: Theme.ui(11), .foregroundColor: Theme.faint])
        }
    }

    /// ステージ側の 1 文字を、見せる種類に直す
    private static func change(for code: Character) -> GitInfo.Change {
        switch code {
        case "A": return .added
        case "D": return .deleted
        case "R", "C": return .renamed
        default: return .modified
        }
    }

    private static func color(for change: GitInfo.Change) -> NSColor {
        switch change {
        case .added, .untracked: return Theme.ok
        case .deleted, .conflicted: return Theme.error
        case .modified, .renamed: return Theme.warning
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        var y: CGFloat = 8
        for row in rows {
            let h = height(of: row)
            if point.y >= y, point.y < y + h, case .file(let index) = row {
                selected = index
                // ダブルクリックでステージを切り替える
                if event.clickCount == 2 { onToggle?() }
                return
            }
            y += h
        }
    }
}
