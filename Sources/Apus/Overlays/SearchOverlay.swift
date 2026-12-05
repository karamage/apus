import AppKit
import ApusCore

/// プロジェクト横断検索（⇧⌘F）および参照検索（Find References）のオーバーレイ。
/// 左にファイル別の結果、右に選択行の前後プレビューを並べる
final class SearchOverlay: OverlayView, NSTextFieldDelegate {
    private let workspace: Workspace
    private let queryField = NSTextField()
    private let filterField = NSTextField()
    private let caseButton = FlatButton("Aa")
    private let regexButton = FlatButton(".*")
    private let askButton = FlatButton(L("Ask Claude"), symbol: "sparkle")
    private let summaryLabel = label("", font: Theme.ui(11.5), color: Theme.muted)
    private let listView = SearchResultList()
    private let listScroll = NSScrollView()
    private let previewView = SearchPreviewView()
    private let previewScroll = NSScrollView()
    private let previewHeader = label("", font: Theme.mono(11.5, .medium), color: Theme.muted)

    private var caseSensitive = false
    private var useRegex = false
    private var searchToken = 0
    private var debounce: DispatchWorkItem?
    private var isReferencesMode = false

    var onOpenMatch: ((String, Int, Int) -> Void)?
    var onAskClaude: ((String, [SearchMatch]) -> Void)?

    init(workspace: Workspace, initialQuery: String = "", titleOverride: String? = nil, fixedMatches: [SearchMatch]? = nil) {
        self.workspace = workspace
        self.isReferencesMode = fixedMatches != nil
        super.init(frame: .zero)

        let searchIcon = NSImageView(image: Theme.symbol("magnifyingglass", 13, .medium)?.tinted(Theme.muted) ?? NSImage())
        searchIcon.translatesAutoresizingMaskIntoConstraints = false

        queryField.isBordered = false
        queryField.drawsBackground = false
        queryField.focusRingType = .none
        queryField.font = Theme.ui(15)
        queryField.textColor = Theme.text
        queryField.delegate = self
        queryField.stringValue = titleOverride ?? initialQuery
        queryField.isEditable = !isReferencesMode
        queryField.placeholderAttributedString = NSAttributedString(
            string: L("Search across project…"),
            attributes: [.font: Theme.serifItalic(15), .foregroundColor: Theme.faint])
        queryField.translatesAutoresizingMaskIntoConstraints = false

        let filterBox = SurfaceView(Theme.ink)
        filterBox.layer?.cornerRadius = 6
        filterBox.layer?.borderWidth = 1
        filterBox.layer?.borderColor = Theme.rule.cgColor
        filterBox.translatesAutoresizingMaskIntoConstraints = false
        filterBox.isHidden = isReferencesMode

        filterField.isBordered = false
        filterField.drawsBackground = false
        filterField.focusRingType = .none
        filterField.font = Theme.mono(11.5)
        filterField.textColor = Theme.text
        filterField.delegate = self
        filterField.placeholderAttributedString = NSAttributedString(
            string: L("files (e.g. *.swift)"),
            attributes: [.font: Theme.mono(11), .foregroundColor: Theme.faint])
        filterField.translatesAutoresizingMaskIntoConstraints = false
        filterBox.addSubview(filterField)
        NSLayoutConstraint.activate([
            filterBox.widthAnchor.constraint(equalToConstant: 152),
            filterBox.heightAnchor.constraint(equalToConstant: 26),
            filterField.leadingAnchor.constraint(equalTo: filterBox.leadingAnchor, constant: 8),
            filterField.trailingAnchor.constraint(equalTo: filterBox.trailingAnchor, constant: -8),
            filterField.centerYAnchor.constraint(equalTo: filterBox.centerYAnchor),
        ])

        caseButton.labelFont = Theme.mono(11.5, .semibold)
        caseButton.toolTip = L("Match Case")
        caseButton.isHidden = isReferencesMode
        caseButton.onClick = { [weak self] in
            guard let self else { return }
            self.caseSensitive.toggle()
            self.caseButton.isProminent = self.caseSensitive
            self.scheduleSearch(immediate: true)
        }

        regexButton.labelFont = Theme.mono(11.5, .semibold)
        regexButton.toolTip = L("Use Regular Expression")
        regexButton.isHidden = isReferencesMode
        regexButton.onClick = { [weak self] in
            guard let self else { return }
            self.useRegex.toggle()
            self.regexButton.isProminent = self.useRegex
            self.scheduleSearch(immediate: true)
        }

        askButton.isHidden = true
        askButton.onClick = { [weak self] in
            guard let self, !self.listView.matches.isEmpty else { return }
            let query = self.queryField.stringValue
            let matches = self.listView.matches
            self.dismiss()
            self.onAskClaude?(query, matches)
        }

        let close = FlatButton("", symbol: "xmark")
        close.toolTip = L("Close (Esc)")
        close.onClick = { [weak self] in self?.dismiss() }

        let controls = NSStackView(views: [caseButton, regexButton, filterBox, askButton, close])
        controls.spacing = 6
        controls.translatesAutoresizingMaskIntoConstraints = false

        let topRule = RuleView()
        let subRule = RuleView(Theme.ruleSoft)
        let split = RuleView()

        listScroll.documentView = listView
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.scrollerStyle = .overlay
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listView.onSelect = { [weak self] match in self?.showPreview(for: match) }
        listView.onOpen = { [weak self] match in self?.open(match) }

        previewScroll.documentView = previewView
        previewScroll.drawsBackground = true
        previewScroll.backgroundColor = Theme.ink
        previewScroll.hasVerticalScroller = true
        previewScroll.hasHorizontalScroller = true
        previewScroll.autohidesScrollers = true
        previewScroll.scrollerStyle = .overlay
        previewScroll.translatesAutoresizingMaskIntoConstraints = false

        previewHeader.lineBreakMode = .byTruncatingMiddle
        previewHeader.translatesAutoresizingMaskIntoConstraints = false
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        for view in [searchIcon, queryField, controls, topRule, summaryLabel, previewHeader, subRule, listScroll, split, previewScroll] as [NSView] {
            card.addSubview(view)
        }

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: 48),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -40),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 56),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -56),

            searchIcon.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            searchIcon.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            queryField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 10),
            queryField.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            queryField.trailingAnchor.constraint(lessThanOrEqualTo: controls.leadingAnchor, constant: -12),
            controls.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            controls.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),

            topRule.topAnchor.constraint(equalTo: card.topAnchor, constant: 48),
            topRule.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            topRule.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            topRule.heightAnchor.constraint(equalToConstant: 1),

            summaryLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            summaryLabel.topAnchor.constraint(equalTo: topRule.bottomAnchor, constant: 7),
            previewHeader.leadingAnchor.constraint(equalTo: split.trailingAnchor, constant: 16),
            previewHeader.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -16),
            previewHeader.centerYAnchor.constraint(equalTo: summaryLabel.centerYAnchor),

            subRule.topAnchor.constraint(equalTo: topRule.bottomAnchor, constant: 28),
            subRule.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            subRule.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            subRule.heightAnchor.constraint(equalToConstant: 1),

            listScroll.topAnchor.constraint(equalTo: subRule.bottomAnchor),
            listScroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            listScroll.widthAnchor.constraint(equalToConstant: 360),
            listScroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),

            split.topAnchor.constraint(equalTo: topRule.bottomAnchor),
            split.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: listScroll.trailingAnchor),
            split.widthAnchor.constraint(equalToConstant: 1),

            previewScroll.topAnchor.constraint(equalTo: subRule.bottomAnchor),
            previewScroll.leadingAnchor.constraint(equalTo: split.trailingAnchor),
            previewScroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -1),
            previewScroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
        ])

        if let fixedMatches {
            applyResults(fixedMatches)
        } else if !initialQuery.isEmpty {
            scheduleSearch(immediate: true)
        } else {
            summaryLabel.stringValue = L("Type to search across {0} files", workspace.files.count)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func present(in parent: NSView) {
        super.present(in: parent)
        if isReferencesMode {
            window?.makeFirstResponder(self)
        } else {
            window?.makeFirstResponder(queryField)
            queryField.currentEditor()?.selectedRange = NSRange(location: queryField.stringValue.utf16.count, length: 0)
        }
    }

    override func layout() {
        super.layout()
        layoutList()
        previewView.updateWidth(to: previewScroll.contentSize.width)
    }

    private func layoutList() {
        listView.frame = NSRect(
            x: 0, y: 0,
            width: max(200, listScroll.contentSize.width),
            height: max(listScroll.contentSize.height, listView.contentHeight))
        listView.needsDisplay = true
    }

    func controlTextDidChange(_ obj: Notification) {
        scheduleSearch(immediate: false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(moveDown(_:)):
            listView.move(by: 1)
            return true
        case #selector(moveUp(_:)):
            listView.move(by: -1)
            return true
        case #selector(insertNewline(_:)):
            if let match = listView.selectedMatch { open(match) }
            return true
        case #selector(cancelOperation(_:)):
            dismiss()
            return true
        default:
            return false
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: dismiss()
        case 125: listView.move(by: 1)
        case 126: listView.move(by: -1)
        case 36, 76:
            if let match = listView.selectedMatch { open(match) }
        default: super.keyDown(with: event)
        }
    }
    override var acceptsFirstResponder: Bool { true }

    private func scheduleSearch(immediate: Bool) {
        debounce?.cancel()
        let query = queryField.stringValue
        guard !query.isEmpty else {
            searchToken += 1
            applyResults([])
            summaryLabel.stringValue = L("Type to search across {0} files", workspace.files.count)
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.runSearch() }
        debounce = work
        if immediate {
            work.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.11, execute: work)
        }
    }

    private func runSearch() {
        let query = queryField.stringValue
        guard !query.isEmpty else { return }
        searchToken += 1
        let token = searchToken
        let root = workspace.root
        let files = workspace.files
        let options = SearchOptions(caseSensitive: caseSensitive, useRegex: useRegex, fileFilter: filterField.stringValue)
        summaryLabel.stringValue = L("Searching…")
        DispatchQueue.global(qos: .userInitiated).async {
            let matches = ProjectSearch.search(query: query, in: root, files: files, options: options, limit: 500)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.searchToken == token else { return }
                self.applyResults(matches)
            }
        }
    }

    private func applyResults(_ matches: [SearchMatch]) {
        listView.set(matches: matches)
        layoutList()
        let fileCount = Set(matches.map(\.path)).count
        if matches.isEmpty {
            summaryLabel.stringValue = queryField.stringValue.isEmpty ? "" : L("No matches")
            previewHeader.stringValue = ""
            previewView.clear()
        } else {
            summaryLabel.stringValue = matches.count == 1
                ? L("1 match in 1 file")
                : L("{0} matches in {1} files", matches.count, fileCount)
        }
        askButton.isHidden = matches.isEmpty
        if let first = listView.selectedMatch {
            showPreview(for: first)
        }
    }

    private func showPreview(for match: SearchMatch) {
        previewHeader.stringValue = "\(match.path):\(match.line + 1)"
        let url = workspace.root.appendingPathComponent(match.path)
        let text: String
        if let openDoc = workspace.document(for: url) {
            text = openDoc.storage.string
        } else {
            text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
        let allLines = text.components(separatedBy: "\n")
        let start = max(0, match.line - 14)
        let end = min(allLines.count, match.line + 20)
        let slice = Array(allLines[start..<end])
        previewView.display(
            lines: slice,
            firstLineNumber: start,
            highlightLine: match.line,
            matchColumn: match.column,
            matchLength: match.length,
            isSwift: url.pathExtension == "swift",
            in: previewScroll)
    }

    private func open(_ match: SearchMatch) {
        dismiss()
        onOpenMatch?(match.path, match.line, match.column)
    }
}

/// 左列: ファイル見出し + マッチ行の仮想化リスト
private final class SearchResultList: NSView {
    private enum Row { case file(String, Int), match(Int) }
    private(set) var matches: [SearchMatch] = []
    private var rows: [Row] = []
    private var selectedIndex = -1 {
        didSet {
            needsDisplay = true
            if let m = selectedMatch { onSelect?(m) }
        }
    }
    var onSelect: ((SearchMatch) -> Void)?
    var onOpen: ((SearchMatch) -> Void)?
    override var isFlipped: Bool { true }
    private static let fileRowHeight: CGFloat = 26
    private static let matchRowHeight: CGFloat = 24

    var selectedMatch: SearchMatch? { matches.indices.contains(selectedIndex) ? matches[selectedIndex] : nil }

    func set(matches: [SearchMatch]) {
        self.matches = matches
        rows = []
        var grouped: [(String, [Int])] = []
        var indicesByFile: [String: Int] = [:]
        for (i, match) in matches.enumerated() {
            if let groupIndex = indicesByFile[match.path] {
                grouped[groupIndex].1.append(i)
            } else {
                indicesByFile[match.path] = grouped.count
                grouped.append((match.path, [i]))
            }
        }
        for (path, indices) in grouped {
            rows.append(.file(path, indices.count))
            for idx in indices { rows.append(.match(idx)) }
        }
        selectedIndex = matches.isEmpty ? -1 : 0
        needsDisplay = true
    }

    var contentHeight: CGFloat {
        rows.reduce(8) { $0 + height(of: $1) } + 8
    }

    private func height(of row: Row) -> CGFloat {
        if case .file = row { return Self.fileRowHeight }
        return Self.matchRowHeight
    }

    func move(by delta: Int) {
        guard !matches.isEmpty else { return }
        selectedIndex = max(0, min(matches.count - 1, selectedIndex + delta))
        scrollToVisible(rectForMatch(selectedIndex))
    }

    private func rectForMatch(_ index: Int) -> NSRect {
        var y: CGFloat = 8
        for row in rows {
            let h = height(of: row)
            if case .match(let idx) = row, idx == index {
                return NSRect(x: 0, y: y, width: bounds.width, height: h)
            }
            y += h
        }
        return .zero
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if let scroll = enclosingScrollView {
            let w = max(200, scroll.contentSize.width)
            let h = max(scroll.contentSize.height, contentHeight)
            if abs(frame.width - w) > 0.5 || abs(frame.height - h) > 0.5 {
                frame = NSRect(x: 0, y: 0, width: w, height: h)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        var y: CGFloat = 8
        for row in rows {
            let h = height(of: row)
            if y + h >= dirtyRect.minY, y <= dirtyRect.maxY {
                switch row {
                case .file(let path, let count):
                    let name = (path as NSString).lastPathComponent
                    let dir = (path as NSString).deletingLastPathComponent
                    let nameAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12, .semibold), .foregroundColor: Theme.text]
                    let nameW = (name as NSString).size(withAttributes: nameAttrs).width
                    (name as NSString).draw(at: NSPoint(x: 16, y: y + 6), withAttributes: nameAttrs)
                    let countStr = "\(count)" as NSString
                    let countAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(10.5), .foregroundColor: Theme.faint]
                    let countW = countStr.size(withAttributes: countAttrs).width
                    countStr.draw(at: NSPoint(x: bounds.width - countW - 14, y: y + 7), withAttributes: countAttrs)
                    if !dir.isEmpty {
                        let avail = bounds.width - (16 + nameW + 8) - countW - 24
                        if avail > 24 {
                            (dir as NSString).draw(
                                with: NSRect(x: 16 + nameW + 8, y: y + 7, width: avail, height: 15),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                attributes: [.font: Theme.ui(11), .foregroundColor: Theme.faint])
                        }
                    }
                case .match(let idx):
                    let match = matches[idx]
                    let rect = NSRect(x: 8, y: y, width: bounds.width - 16, height: h - 1)
                    if idx == selectedIndex {
                        Theme.sky.withAlphaComponent(0.14).setFill()
                        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
                    }
                    let lineNum = "\(match.line + 1)" as NSString
                    let numAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(10.5), .foregroundColor: Theme.faint]
                    let numW = lineNum.size(withAttributes: numAttrs).width
                    lineNum.draw(at: NSPoint(x: rect.minX + 36 - numW, y: y + 5), withAttributes: numAttrs)

                    let preview = NSMutableAttributedString(
                        string: match.preview,
                        attributes: [.font: Theme.mono(11.5), .foregroundColor: idx == selectedIndex ? Theme.text : Theme.muted])
                    let nsLen = (match.preview as NSString).length
                    let loc = max(0, min(nsLen, match.previewMatchLocation))
                    let len = min(match.length, max(0, nsLen - loc))
                    if len > 0 {
                        preview.addAttributes(
                            [.foregroundColor: Theme.dawn, .font: Theme.mono(11.5, .semibold), .backgroundColor: Theme.dawn.withAlphaComponent(0.14)],
                            range: NSRange(location: loc, length: len))
                    }
                    preview.draw(
                        with: NSRect(x: rect.minX + 46, y: y + 4, width: rect.width - 54, height: 16),
                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                }
            }
            y += h
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        var y: CGFloat = 8
        for row in rows {
            let h = height(of: row)
            if point.y >= y, point.y < y + h, case .match(let idx) = row {
                selectedIndex = idx
                if event.clickCount == 2 { onOpen?(matches[idx]) }
                return
            }
            y += h
        }
    }
}

/// 右列: 選択した検索結果の前後コードプレビュー（Swift 構文ハイライト付き）
private final class SearchPreviewView: NSView {
    private static let rowHeight: CGFloat = 19
    private var lines: [String] = []
    private var firstLineNumber = 0
    private var highlightLine = -1
    private var matchColumn = 0
    private var matchLength = 0
    private var isSwift = false
    private var contentWidth: CGFloat = 400
    override var isFlipped: Bool { true }

    func clear() {
        lines = []
        needsDisplay = true
    }

    func updateWidth(to minWidth: CGFloat) {
        let width = max(minWidth, contentWidth)
        if abs(frame.width - width) > 0.5 { frame.size.width = width }
    }

    func display(
        lines: [String], firstLineNumber: Int, highlightLine: Int,
        matchColumn: Int, matchLength: Int, isSwift: Bool, in scroll: NSScrollView
    ) {
        self.lines = lines
        self.firstLineNumber = firstLineNumber
        self.highlightLine = highlightLine
        self.matchColumn = matchColumn
        self.matchLength = matchLength
        self.isSwift = isSwift
        let longest = lines.max { $0.count < $1.count } ?? ""
        contentWidth = (longest as NSString).size(withAttributes: [.font: Theme.mono(12)]).width + 90
        frame = NSRect(
            x: 0, y: 0,
            width: max(scroll.contentSize.width, contentWidth),
            height: max(scroll.contentSize.height, CGFloat(lines.count) * Self.rowHeight + 24))
        needsDisplay = true
        let targetRow = max(0, highlightLine - firstLineNumber)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, CGFloat(targetRow) * Self.rowHeight - scroll.contentSize.height * 0.35)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if let scroll = enclosingScrollView {
            let w = max(scroll.contentSize.width, contentWidth)
            let h = max(scroll.contentSize.height, CGFloat(lines.count) * Self.rowHeight + 24)
            if abs(frame.width - w) > 0.5 || abs(frame.height - h) > 0.5 {
                frame = NSRect(x: 0, y: 0, width: w, height: h)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.ink.setFill()
        dirtyRect.fill()
        let numAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(10.5), .foregroundColor: Theme.faint]
        let lexer = isSwift ? SwiftLexer() : nil
        for (i, raw) in lines.enumerated() {
            let lineNum = firstLineNumber + i
            let y = 12 + CGFloat(i) * Self.rowHeight
            let rowRect = NSRect(x: 0, y: y, width: bounds.width, height: Self.rowHeight)
            if lineNum == highlightLine {
                Theme.sky.withAlphaComponent(0.11).setFill()
                rowRect.fill()
                Theme.dawn.setFill()
                NSRect(x: 0, y: y, width: 2.5, height: Self.rowHeight).fill()
            }
            let numStr = "\(lineNum + 1)" as NSString
            numStr.draw(at: NSPoint(x: 48 - numStr.size(withAttributes: numAttrs).width, y: y + 3), withAttributes: numAttrs)
            let attributed = NSMutableAttributedString(string: raw, attributes: [.font: Theme.mono(12), .foregroundColor: Theme.text])
            if let lexer {
                for token in lexer.tokenize(raw) where token.kind != .plain {
                    attributed.addAttribute(.foregroundColor, value: Theme.color(for: token.kind), range: NSRange(location: token.location, length: token.length))
                }
            }
            if lineNum == highlightLine {
                let nsLen = (raw as NSString).length
                let loc = max(0, min(nsLen, matchColumn))
                let len = min(matchLength, max(0, nsLen - loc))
                if len > 0 {
                    attributed.addAttribute(.backgroundColor, value: Theme.dawn.withAlphaComponent(0.26), range: NSRange(location: loc, length: len))
                }
            }
            attributed.draw(at: NSPoint(x: 62, y: y + 2))
        }
    }
}
