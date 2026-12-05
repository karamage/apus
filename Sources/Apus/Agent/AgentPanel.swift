import AppKit
import ApusCore

/// 右側の Claude パネル
final class AgentPanel: NSView, NSTextViewDelegate {
    private let titleLabel = label("Claude", font: Theme.serif(16, .medium), color: Theme.text)
    private let sessionLabel = label(L("New conversation"), font: Theme.ui(11), color: Theme.faint)
    private let modeControl = ModeToggle()
    private let modelButton = FlatButton(L("Default"), symbol: nil)
    private let newButton = FlatButton("", symbol: "square.and.pencil")
    private let transcript = NSTextView()
    private let transcriptScroll = NSScrollView()
    private let composer = ComposerView()
    private let changesBar = ChangesBar()
    private let emptyState = AgentEmptyState()
    private var changesHeight: NSLayoutConstraint!

    var session: AgentSession? { didSet { bindSession() } }
    var contextProvider: (() -> (String?, String))?
    var onOpenFile: ((String, Int?) -> Void)?
    var onReviewChanges: (() -> Void)?
    var onBusy: ((Bool) -> Void)?
    var onStatus: ((String) -> Void)?

    private var streamStart: Int?
    private var streamText = ""
    private var renderScheduled = false
    private var toolMarks: [String: Int] = [:]
    private var thinkingShown = false
    /// 直前に足したのが作業ログか。本文と作業ログの境目にだけ余白を入れる
    private var lastWasTool = false
    private var model: String? {
        didSet {
            modelButton.title = (model.map { $0.capitalized } ?? L("Default model")) + "  ▾"
            UserDefaults.standard.set(model, forKey: "claudeModel")
        }
    }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.deep.cgColor
        model = UserDefaults.standard.string(forKey: "claudeModel")
        modelButton.title = (model.map { $0.capitalized } ?? L("Default model")) + "  ▾"
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        let rule = RuleView()
        addSubview(rule)
        let titleStack = NSStackView(views: [titleLabel, sessionLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 1
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleStack)
        let controls = NSStackView(views: [modeControl, modelButton, newButton])
        controls.spacing = 4
        controls.translatesAutoresizingMaskIntoConstraints = false
        addSubview(controls)
        modelButton.labelFont = Theme.ui(11.5, .medium)
        modelButton.onClick = { [weak self] in self?.showModelMenu() }
        newButton.onClick = { [weak self] in self?.newConversation() }
        newButton.toolTip = L("New conversation")
        modeControl.onChange = { [weak self] mode in
            UserDefaults.standard.set(mode.rawValue, forKey: "agentMode")
            self?.composer.placeholder = mode == .ask ? L("Ask about this project…") : L("Describe a change…")
        }
        if let saved = UserDefaults.standard.string(forKey: "agentMode"), let mode = AgentMode(rawValue: saved) {
            modeControl.mode = mode
        }

        let headerRule = RuleView(Theme.ruleSoft)
        addSubview(headerRule)

        transcript.isEditable = false
        transcript.isSelectable = true
        transcript.drawsBackground = false
        transcript.textContainerInset = NSSize(width: 18, height: 16)
        transcript.isVerticallyResizable = true
        transcript.autoresizingMask = [.width]
        transcript.textContainer?.widthTracksTextView = true
        transcript.delegate = self
        transcript.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        transcriptScroll.documentView = transcript
        transcriptScroll.drawsBackground = false
        transcriptScroll.hasVerticalScroller = true
        transcriptScroll.scrollerStyle = .overlay
        transcriptScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(transcriptScroll)
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyState)

        changesBar.translatesAutoresizingMaskIntoConstraints = false
        changesBar.onReview = { [weak self] in self?.onReviewChanges?() }
        addSubview(changesBar)

        composer.translatesAutoresizingMaskIntoConstraints = false
        composer.onSubmit = { [weak self] text in self?.submit(text) }
        composer.onStop = { [weak self] in self?.session?.cancel() }
        addSubview(composer)

        changesHeight = changesBar.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            rule.topAnchor.constraint(equalTo: topAnchor),
            rule.bottomAnchor.constraint(equalTo: bottomAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.widthAnchor.constraint(equalToConstant: 1),
            titleStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            titleStack.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            controls.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            controls.centerYAnchor.constraint(equalTo: titleStack.centerYAnchor),
            titleStack.trailingAnchor.constraint(lessThanOrEqualTo: controls.leadingAnchor, constant: -8),
            headerRule.topAnchor.constraint(equalTo: topAnchor, constant: 56),
            headerRule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            headerRule.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerRule.heightAnchor.constraint(equalToConstant: 1),
            transcriptScroll.topAnchor.constraint(equalTo: headerRule.bottomAnchor),
            transcriptScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            transcriptScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            transcriptScroll.bottomAnchor.constraint(equalTo: changesBar.topAnchor),
            emptyState.topAnchor.constraint(equalTo: headerRule.bottomAnchor),
            emptyState.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            emptyState.trailingAnchor.constraint(equalTo: trailingAnchor),
            emptyState.bottomAnchor.constraint(equalTo: changesBar.topAnchor),
            changesBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            changesBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            changesBar.bottomAnchor.constraint(equalTo: composer.topAnchor),
            changesHeight,
            composer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            composer.trailingAnchor.constraint(equalTo: trailingAnchor),
            composer.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        emptyState.onSuggestion = { [weak self] text in self?.submit(text) }
    }

    func focus() {
        window?.makeFirstResponder(composer.textView)
    }

    func prefill(_ text: String, send: Bool) {
        if send {
            submit(text)
        } else {
            composer.textView.string = text
            composer.textDidChange(Notification(name: NSText.didChangeNotification))
            focus()
        }
    }

    private func showModelMenu() {
        let menu = NSMenu()
        for (title, value) in [(L("Default"), nil), ("Opus", "opus"), ("Sonnet", "sonnet"), ("Haiku", "haiku")] as [(String, String?)] {
            let item = NSMenuItem(title: title, action: #selector(pickModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = value == model ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: modelButton.bounds.height + 4), in: modelButton)
    }

    @objc private func pickModel(_ sender: NSMenuItem) { model = sender.representedObject as? String }

    func newConversation() {
        session?.reset()
        transcript.textStorage?.setAttributedString(NSAttributedString())
        streamStart = nil
        toolMarks = [:]
        sessionLabel.stringValue = L("New conversation")
        setChanges([])
        emptyState.isHidden = false
    }

    private func bindSession() {
        guard let session else { return }
        session.onEvent = { [weak self] event in self?.handle(event) }
        session.onFailure = { [weak self] message in self?.showFailure(message) }
        session.onRunningChanged = { [weak self] running in
            guard let self else { return }
            self.composer.isRunning = running
            self.onBusy?(running)
            if !running { self.removeThinking() }
        }
        session.onChanges = { [weak self] changes in self?.setChanges(changes) }
    }

    private func submit(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let session, !session.isRunning else { return }
        guard ClaudeRun.isAvailable else {
            showFailure(L("The claude command was not found. Install Claude Code (https://claude.com/claude-code), then reopen Apus."))
            return
        }
        emptyState.isHidden = true
        composer.clear()
        setChanges([])
        appendUser(text)
        let (context, label) = contextProvider?() ?? (nil, "")
        _ = label
        streamStart = nil
        streamText = ""
        showThinking()
        session.send(text, mode: modeControl.mode, model: model, context: context)
    }

    // MARK: Transcript

    private var storage: NSTextStorage { transcript.textStorage! }

    private func append(_ text: NSAttributedString) {
        let atBottom = transcriptScroll.contentView.bounds.maxY >= transcript.bounds.height - 40
        storage.append(text)
        if atBottom { transcript.scrollToEndOfDocument(nil) }
    }

    private func appendUser(_ text: String) {
        lastWasTool = false
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.25
        style.paragraphSpacingBefore = storage.length == 0 ? 0 : 22
        style.paragraphSpacing = 10
        let rendered = NSMutableAttributedString(
            string: text + "\n", attributes: [.font: Theme.serif(15), .foregroundColor: Theme.text, .paragraphStyle: style])
        append(rendered)
    }

    private func showThinking() {
        guard !thinkingShown else { return }
        thinkingShown = true
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 6
        append(NSAttributedString(string: L("Thinking…\n"), attributes: [.font: Theme.serifItalic(13), .foregroundColor: Theme.faint, .paragraphStyle: style, .init("apus.thinking"): true]))
        onStatus?(L("Claude is thinking…"))
    }

    private func removeThinking() {
        guard thinkingShown else { return }
        thinkingShown = false
        var found: NSRange?
        storage.enumerateAttribute(.init("apus.thinking"), in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            if value != nil {
                found = range
                stop.pointee = true
            }
        }
        if let found {
            storage.deleteCharacters(in: found)
            if let start = streamStart, start > found.location { streamStart = start - found.length }
            for (id, mark) in toolMarks where mark > found.location { toolMarks[id] = mark - found.length }
        }
    }

    private func handle(_ event: ClaudeEvent) {
        switch event {
        case .started:
            break
        case .thinking:
            if streamStart == nil { onStatus?(L("Claude is thinking…")) }
        case .textDelta(let text):
            removeThinking()
            if streamStart == nil {
                streamStart = storage.length
                streamText = ""
            }
            streamText += text
            scheduleRender()
            onStatus?(L("Claude is writing…"))
        case .textComplete(let text):
            removeThinking()
            if streamStart == nil {
                streamStart = storage.length
            }
            streamText = text
            renderStream()
            closeStream()
        case .toolUse(let id, let name, let summary, let path):
            removeThinking()
            closeStream()
            appendTool(id: id, name: name, summary: summary, path: path)
            onStatus?(summary)
        case .toolResult(let id, let isError, _):
            markTool(id, failed: isError)
            showThinking()
        case .finished(let result):
            removeThinking()
            closeStream()
            if result.isError, !result.text.isEmpty { showFailure(result.text) }
            appendFooter(result)
            let turns = max(1, session?.turns ?? 1)
            sessionLabel.stringValue = (turns == 1 ? L("1 turn, resumable") : L("{0} turns, resumable", turns))
            onStatus?("")
        }
    }

    private func scheduleRender() {
        guard !renderScheduled else { return }
        renderScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.033) { [weak self] in
            self?.renderScheduled = false
            self?.renderStream()
        }
    }

    private func renderStream() {
        guard let start = streamStart, start <= storage.length else { return }
        let rendered = NSMutableAttributedString(attributedString: Markdown.render(streamText))
        if lastWasTool, rendered.length > 0 {
            // 作業ログの直後の本文は、少し離して始める
            let first = (rendered.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? Markdown.bodyStyle()
            first.paragraphSpacingBefore = 10
            let firstParagraph = (rendered.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
            rendered.addAttribute(.paragraphStyle, value: first, range: firstParagraph)
        }
        rendered.append(NSAttributedString(string: "\n"))
        let atBottom = transcriptScroll.contentView.bounds.maxY >= transcript.bounds.height - 40
        storage.replaceCharacters(in: NSRange(location: start, length: storage.length - start), with: rendered)
        if atBottom { transcript.scrollToEndOfDocument(nil) }
    }

    private func closeStream() {
        if streamStart != nil {
            renderStream()
            lastWasTool = false
        }
        streamStart = nil
        streamText = ""
    }

    private func appendTool(id: String, name: String, summary: String, path: String?) {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 3
        style.paragraphSpacingBefore = lastWasTool ? 0 : 6
        style.headIndent = 16
        lastWasTool = true
        let line = NSMutableAttributedString()
        toolMarks[id] = storage.length
        let glyphColor = ToolSummary.isMutating(name) ? Theme.dawn : Theme.faint
        line.append(NSAttributedString(string: "◦ ", attributes: [.font: Theme.mono(11), .foregroundColor: glyphColor, .paragraphStyle: style]))
        var attrs: [NSAttributedString.Key: Any] = [
            .font: Theme.mono(11.5), .foregroundColor: ToolSummary.isMutating(name) ? Theme.text : Theme.muted, .paragraphStyle: style,
        ]
        if let path { attrs[.link] = URL(string: "apus-open:" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)) }
        line.append(NSAttributedString(string: summary, attributes: attrs))
        line.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
        append(line)
    }

    private func markTool(_ id: String, failed: Bool) {
        guard let mark = toolMarks.removeValue(forKey: id), mark < storage.length else { return }
        // 同じ長さの 1 文字に置き換えるので、後ろの位置はずれない
        storage.replaceCharacters(
            in: NSRange(location: mark, length: 1),
            with: NSAttributedString(string: failed ? "×" : "•", attributes: [.font: Theme.mono(11), .foregroundColor: failed ? Theme.error : Theme.ok.withAlphaComponent(0.8)]))
    }

    private func appendFooter(_ result: ClaudeResult) {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 4
        style.paragraphSpacing = 4
        var parts = [String(format: "%.1fs", Double(result.durationMs) / 1000)]
        if result.costUSD > 0 { parts.append(String(format: "$%.3f", result.costUSD)) }
        append(NSAttributedString(string: parts.joined(separator: "   ") + "\n", attributes: [.font: Theme.ui(10.5), .foregroundColor: Theme.faint, .paragraphStyle: style]))
    }

    private func showFailure(_ message: String) {
        removeThinking()
        closeStream()
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 6
        style.paragraphSpacing = 8
        style.lineHeightMultiple = 1.25
        append(NSAttributedString(string: message + "\n", attributes: [.font: Theme.ui(12), .foregroundColor: Theme.error, .paragraphStyle: style]))
        onStatus?("")
    }

    func setChanges(_ changes: [ProjectSnapshot.Change]) {
        changesBar.changes = changes
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Theme.reduceMotion ? 0 : 0.22
            context.allowsImplicitAnimation = true
            changesHeight.animator().constant = changes.isEmpty ? 0 : 44
            layoutSubtreeIfNeeded()
        }
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = link as? URL else { return false }
        if url.scheme == "apus-open" {
            let path = String(url.absoluteString.dropFirst("apus-open:".count)).removingPercentEncoding ?? ""
            onOpenFile?(path, nil)
            return true
        }
        NSWorkspace.shared.open(url)
        return true
    }

    /// スクリーンショットとデモ用。実際の claude を呼ばずに会話の見た目を再生する
    func playDemo(events: [ClaudeEvent], prompt: String) {
        emptyState.isHidden = true
        appendUser(prompt)
        for event in events { handle(event) }
    }
}
