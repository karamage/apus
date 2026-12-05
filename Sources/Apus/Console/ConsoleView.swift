import AppKit
import ApusCore

/// ビルドと実行の出力、それに拾った問題の一覧
final class ConsoleView: NSView {
    let textView = NSTextView()
    let scroll = NSScrollView()
    let titleLabel = label(L("Output"), font: Theme.ui(11.5, .semibold), color: Theme.text)
    let detailLabel = label("", font: Theme.ui(11.5), color: Theme.muted)
    let actions = NSStackView()
    var onOpenIssue: ((BuildIssue) -> Void)?
    private(set) var issues: [BuildIssue] = []
    private var pendingLines: [(String, StreamingProcess.Stream)] = []
    private var flushScheduled = false
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.deep.cgColor
        let rule = RuleView()
        addSubview(rule)
        let header = NSStackView(views: [titleLabel, detailLabel])
        header.spacing = 10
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
        NSLayoutConstraint.activate([
            rule.topAnchor.constraint(equalTo: topAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.centerYAnchor.constraint(equalTo: topAnchor, constant: 17),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            actions.centerYAnchor.constraint(equalTo: topAnchor, constant: 17),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 32),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func begin(_ command: String) {
        issues = []
        pendingLines = []
        textView.textStorage?.setAttributedString(
            NSAttributedString(string: "$ \(command)\n", attributes: [.font: Theme.mono(11.5, .medium), .foregroundColor: Theme.text]))
        titleLabel.stringValue = L("Output")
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
        let text = NSMutableAttributedString(string: line + "\n", attributes: base)
        let file = (issue.path as NSString).lastPathComponent
        let location = "\(file):\(issue.line)"
        let display = NSMutableAttributedString(string: "", attributes: base)
        display.append(NSAttributedString(string: issue.severity == .error ? "● " : "▲ ", attributes: [.font: Theme.mono(10), .foregroundColor: color]))
        display.append(NSAttributedString(string: location, attributes: [.font: Theme.mono(11.5, .medium), .foregroundColor: color, .link: URL(string: "apus-issue:\(index)")!]))
        display.append(NSAttributedString(string: "  " + issue.message + "\n", attributes: [.font: Theme.mono(11.5), .foregroundColor: Theme.text]))
        _ = text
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
