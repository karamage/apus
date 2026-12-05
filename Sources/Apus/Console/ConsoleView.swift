import AppKit
import ApusCore

/// 下部パネル。「出力（Output）」と「問題（Problems）」の 2 つのタブを切り替える
final class ConsoleView: NSView {
    enum Tab { case output, problems }

    struct ProblemItem: Equatable {
        var path: String
        var displayPath: String
        var line: Int  // 0 始まり
        var column: Int  // 0 始まり
        var severity: DiagnosticSeverity
        var message: String
    }

    let textView = NSTextView()
    let scroll = NSScrollView()
    private let outputTab = FlatButton(L("Output"))
    private let problemsTab = FlatButton(L("Problems"))
    let detailLabel = label("", font: Theme.ui(11.5), color: Theme.muted)
    let actions = NSStackView()
    private let problemsScroll = NSScrollView()
    private let problemsList = ProblemsListView()

    var onOpenIssue: ((BuildIssue) -> Void)?
    var onOpenProblem: ((ProblemItem) -> Void)?
    var onFixProblems: (([ProblemItem]) -> Void)?
    private(set) var issues: [BuildIssue] = []
    private(set) var problems: [ProblemItem] = []
    private(set) var activeTab: Tab = .output
    private var pendingLines: [(String, StreamingProcess.Stream)] = []
    private var flushScheduled = false
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.deep.cgColor
        let rule = RuleView()
        addSubview(rule)

        outputTab.labelFont = Theme.ui(11.5, .semibold)
        problemsTab.labelFont = Theme.ui(11.5, .semibold)
        outputTab.onClick = { [weak self] in self?.selectTab(.output) }
        problemsTab.onClick = { [weak self] in self?.selectTab(.problems) }

        let header = NSStackView(views: [outputTab, problemsTab, detailLabel])
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        actions.spacing = 2
        actions.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actions)

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 6)
        textView.font = Theme.mono(11.5)
        textView.textColor = Theme.muted
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.linkTextAttributes = [.foregroundColor: Theme.text, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        textView.delegate = self
        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        problemsList.onSelect = { [weak self] item in self?.onOpenProblem?(item) }
        problemsScroll.documentView = problemsList
        problemsScroll.drawsBackground = false
        problemsScroll.hasVerticalScroller = true
        problemsScroll.scrollerStyle = .overlay
        problemsScroll.translatesAutoresizingMaskIntoConstraints = false
        problemsScroll.isHidden = true
        addSubview(problemsScroll)

        NSLayoutConstraint.activate([
            rule.topAnchor.constraint(equalTo: topAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            header.centerYAnchor.constraint(equalTo: topAnchor, constant: 17),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            actions.centerYAnchor.constraint(equalTo: topAnchor, constant: 17),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 32),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            problemsScroll.topAnchor.constraint(equalTo: topAnchor, constant: 32),
            problemsScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            problemsScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            problemsScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateTabAppearance()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layoutProblemsList()
    }

    func selectTab(_ tab: Tab) {
        activeTab = tab
        scroll.isHidden = tab != .output
        problemsScroll.isHidden = tab != .problems
        detailLabel.isHidden = tab != .output
        updateTabAppearance()
        if tab == .problems { layoutProblemsList() }
    }

    private func updateTabAppearance() {
        outputTab.tint = activeTab == .output ? Theme.text : Theme.muted
        outputTab.isProminent = activeTab == .output
        problemsTab.tint = activeTab == .problems ? Theme.text : Theme.muted
        problemsTab.isProminent = activeTab == .problems
    }

    func setProblems(_ items: [ProblemItem]) {
        problems = items.sorted { lhs, rhs in
            if lhs.severity != rhs.severity { return lhs.severity < rhs.severity }
            if lhs.displayPath != rhs.displayPath { return lhs.displayPath < rhs.displayPath }
            return lhs.line < rhs.line
        }
        let count = problems.count
        problemsTab.title = count > 0 ? "\(L("Problems")) (\(count))" : L("Problems")
        problemsList.items = problems
        layoutProblemsList()
    }

    private func layoutProblemsList() {
        let width = max(200, problemsScroll.contentSize.width)
        let height = max(problemsScroll.contentSize.height, problemsList.contentHeight)
        problemsList.frame = NSRect(x: 0, y: 0, width: width, height: height)
        problemsList.needsDisplay = true
    }

    func begin(_ command: String) {
        issues = []
        pendingLines = []
        selectTab(.output)
        textView.textStorage?.setAttributedString(
            NSAttributedString(string: "$ \(command)\n", attributes: [.font: Theme.mono(11.5, .medium), .foregroundColor: Theme.text]))
        detailLabel.stringValue = command
    }

    /// 出力はまとめて流し込む。1 行ずつ描くと大量のビルドログで固まる
    func append(_ line: String, stream: StreamingProcess.Stream) {
        if let issue = BuildOutputParser.parse(line: line), issue.severity != .information {
            if !issues.contains(issue) { issues.append(issue) }
        }
        pendingLines.append((line, stream))
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.flush() }
    }

    private func flush() {
        flushScheduled = false
        guard let storage = textView.textStorage, !pendingLines.isEmpty else { return }
        let atBottom = scroll.contentView.bounds.maxY >= textView.bounds.height - 30
        let chunk = NSMutableAttributedString()
        for (line, stream) in pendingLines {
            chunk.append(render(line, stream: stream))
        }
        pendingLines = []
        storage.beginEditing()
        storage.append(chunk)
        // 長すぎる出力は頭から捨てる
        if storage.length > 400_000 { storage.deleteCharacters(in: NSRange(location: 0, length: storage.length - 300_000)) }
        storage.endEditing()
        if atBottom { textView.scrollToEndOfDocument(nil) }
    }

    private func render(_ line: String, stream: StreamingProcess.Stream) -> NSAttributedString {
        let base: [NSAttributedString.Key: Any] = [.font: Theme.mono(11.5), .foregroundColor: stream == .stderr ? Theme.muted : Theme.text.withAlphaComponent(0.78)]
        guard let issue = BuildOutputParser.parse(line: line), let index = issues.firstIndex(of: issue) else {
            return NSAttributedString(string: line + "\n", attributes: base)
        }
        let color = Theme.severityColor(issue.severity)
        let file = (issue.path as NSString).lastPathComponent
        let location = "\(file):\(issue.line)"
        let display = NSMutableAttributedString(string: "", attributes: base)
        display.append(NSAttributedString(string: issue.severity == .error ? "● " : "▲ ", attributes: [.font: Theme.mono(10), .foregroundColor: color]))
        display.append(NSAttributedString(string: location, attributes: [.font: Theme.mono(11.5, .medium), .foregroundColor: color, .link: URL(string: "apus-issue:\(index)")!]))
        display.append(NSAttributedString(string: "  " + issue.message + "\n", attributes: [.font: Theme.mono(11.5), .foregroundColor: Theme.text]))
        return display
    }

    func finish(code: Int32, duration: TimeInterval) {
        flush()
        let errors = issues.filter { $0.severity == .error }.count
        let warnings = issues.filter { $0.severity == .warning }.count
        let seconds = String(format: "%.1fs", duration)
        let summary: String
        if code == 0 {
            summary = warnings > 0 ? (warnings == 1 ? L("Succeeded in {0} with 1 warning", seconds) : L("Succeeded in {0} with {1} warnings", seconds, warnings)) : L("Succeeded in {0}", seconds)
        } else if code == 15 || code == -15 {
            summary = L("Stopped")
        } else {
            summary = errors > 0 ? (errors == 1 ? L("Failed with 1 error in {0}", seconds) : L("Failed with {0} errors in {1}", errors, seconds)) : L("Exited with code {0} after {1}", code, seconds)
        }
        textView.textStorage?.append(
            NSAttributedString(string: "\n" + summary + "\n", attributes: [.font: Theme.ui(12, .medium), .foregroundColor: code == 0 ? Theme.ok : Theme.error]))
        textView.scrollToEndOfDocument(nil)
        detailLabel.stringValue = summary
    }

    func setActions(_ buttons: [NSView]) {
        actions.arrangedSubviews.forEach { $0.removeFromSuperview() }
        buttons.forEach { actions.addArrangedSubview($0) }
    }
}

extension ConsoleView: NSTextViewDelegate {
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = link as? URL, url.scheme == "apus-issue", let index = Int(url.absoluteString.dropFirst("apus-issue:".count)),
            issues.indices.contains(index)
        else { return false }
        onOpenIssue?(issues[index])
        return true
    }
}

/// 問題一覧（LSP 診断 + ビルドエラー）。クリックで該当箇所へジャンプする
private final class ProblemsListView: NSView {
    var items: [ConsoleView.ProblemItem] = [] { didSet { hoverIndex = nil; needsDisplay = true } }
    var onSelect: ((ConsoleView.ProblemItem) -> Void)?
    private var hoverIndex: Int? { didSet { if hoverIndex != oldValue { needsDisplay = true } } }
    private static let rowHeight: CGFloat = 26
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    var contentHeight: CGFloat { max(48, CGFloat(items.count) * Self.rowHeight + 12) }

    override func draw(_ dirtyRect: NSRect) {
        if items.isEmpty {
            (L("No problems detected.") as NSString).draw(
                at: NSPoint(x: 16, y: 12),
                withAttributes: [.font: Theme.serifItalic(13), .foregroundColor: Theme.faint])
            return
        }
        let first = max(0, Int((dirtyRect.minY - 6) / Self.rowHeight))
        let last = min(items.count, Int((dirtyRect.maxY - 6) / Self.rowHeight) + 1)
        guard first < last else { return }
        for index in first..<last {
            let item = items[index]
            let y = 6 + CGFloat(index) * Self.rowHeight
            let rect = NSRect(x: 8, y: y, width: bounds.width - 16, height: Self.rowHeight - 2)
            if hoverIndex == index {
                Theme.hover.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            }
            let color = Theme.severityColor(item.severity)
            let glyph = item.severity == .error ? "●" : item.severity == .warning ? "▲" : "·"
            (glyph as NSString).draw(at: NSPoint(x: rect.minX + 8, y: y + 5), withAttributes: [.font: Theme.mono(10), .foregroundColor: color])

            let location = "\(item.displayPath):\(item.line + 1)" as NSString
            let locAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(11.5, .medium), .foregroundColor: Theme.muted]
            let locW = location.size(withAttributes: locAttrs).width
            location.draw(at: NSPoint(x: rect.maxX - locW - 10, y: y + 4), withAttributes: locAttrs)

            let firstLine = item.message.split(separator: "\n").first.map(String.init) ?? item.message
            let msgAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12), .foregroundColor: Theme.text]
            let avail = rect.width - 26 - locW - 22
            if avail > 20 {
                (firstLine as NSString).draw(
                    with: NSRect(x: rect.minX + 24, y: y + 4, width: avail, height: 17),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: msgAttrs)
            }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = Int((point.y - 6) / Self.rowHeight)
        hoverIndex = items.indices.contains(index) ? index : nil
    }
    override func mouseExited(with event: NSEvent) { hoverIndex = nil }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = Int((point.y - 6) / Self.rowHeight)
        if items.indices.contains(index) { onSelect?(items[index]) }
    }
    override func resetCursorRects() { if !items.isEmpty { addCursorRect(bounds, cursor: .pointingHand) } }
}
