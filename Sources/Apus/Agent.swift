import AppKit
import ApusCore

/// Claude との会話と、その間に Claude がしたことの記録。
/// 1 回の質問ごとに `claude -p` を起こし、2 回目からは --resume で同じ会話を続ける
@MainActor
final class AgentSession {
    private(set) var sessionID: String?
    private(set) var isRunning = false
    private(set) var turns = 0
    private var run: ClaudeRun?
    private var snapshot: ProjectSnapshot?
    private var touched = Set<String>()
    private(set) var lastChanges: [ProjectSnapshot.Change] = []
    var lastSnapshot: ProjectSnapshot? { snapshot }
    let root: URL

    var onEvent: ((ClaudeEvent) -> Void)?
    var onFailure: ((String) -> Void)?
    var onRunningChanged: ((Bool) -> Void)?
    var onChanges: (([ProjectSnapshot.Change]) -> Void)?

    init(root: URL) { self.root = root }

    func reset() {
        cancel()
        sessionID = nil
        turns = 0
        lastChanges = []
        snapshot = nil
    }

    func send(_ prompt: String, mode: AgentMode, model: String?, context: String?) {
        guard !isRunning else { return }
        isRunning = true
        onRunningChanged?(true)
        touched = []
        let root = root
        let resume = sessionID
        // 実行前の中身を覚える。ファイル数が多くても別スレッドなので画面は止まらない
        DispatchQueue.global(qos: .userInitiated).async {
            let snapshot = mode == .edit ? ProjectSnapshot.capture(root) : nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.snapshot = snapshot
                let system = """
                    You are working inside Apus, a lightweight native IDE for Swift. The project root is the \
                    current working directory. Apus shows the user every file you change as a diff they can \
                    revert, so edit files directly instead of pasting whole files into the reply. Keep replies \
                    short and concrete. \(mode == .ask ? "This turn is read-only: explain, do not edit." : "")
                    \(context ?? "")
                    """
                let invocation = ClaudeInvocation(
                    prompt: prompt, mode: mode, model: model, resumeSessionID: resume, appendSystemPrompt: system)
                let run = ClaudeRun()
                self.run = run
                // Xcode プロジェクトでは、Claude が走らせる xcodebuild にも Xcode の場所を教える。
                // xcode-select が CommandLineTools を指したままでも動くように
                let environment: [String: String]?
                switch ProjectScanner.detectKind(root) {
                case .xcodeProject, .xcodeWorkspace: environment = Toolchain.hasXcode() ? Toolchain.xcodeEnvironment : nil
                default: environment = nil
                }
                run.start(
                    invocation, cwd: root.path, environment: environment,
                    onEvent: { event in
                        DispatchQueue.main.async { [weak self] in self?.handle(event) }
                    },
                    onFailure: { message in
                        DispatchQueue.main.async { [weak self] in self?.fail(message) }
                    })
            }
        }
    }

    func cancel() {
        run?.cancel()
    }

    private func handle(_ event: ClaudeEvent) {
        switch event {
        case .started(let id, _):
            sessionID = id
        case .toolUse(_, let name, _, let path):
            if ToolSummary.isMutating(name), let path { touched.insert(path) }
        case .finished(let result):
            if let id = result.sessionID { sessionID = id }
            turns += 1
            finish()
        default:
            break
        }
        onEvent?(event)
    }

    private func fail(_ message: String) {
        onFailure?(message)
        finish()
    }

    private func finish() {
        guard isRunning else { return }
        isRunning = false
        run = nil
        onRunningChanged?(false)
        guard let snapshot else { return }
        let touched = touched
        DispatchQueue.global(qos: .userInitiated).async {
            let changes = snapshot.changes(touched: touched)
            DispatchQueue.main.async { [weak self] in
                self?.lastChanges = changes
                self?.onChanges?(changes)
            }
        }
    }

    func setDemoChanges(_ changes: [ProjectSnapshot.Change]) { lastChanges = changes }

    func revert(_ change: ProjectSnapshot.Change) throws {
        try snapshot?.revert(change)
        lastChanges.removeAll { $0 == change }
        onChanges?(lastChanges)
    }
}

/// 右側の Claude パネル
final class AgentPanel: NSView, NSTextViewDelegate {
    private let titleLabel = label("Claude", font: Theme.serif(16, .medium), color: Theme.text)
    private let sessionLabel = label("New conversation", font: Theme.ui(11), color: Theme.faint)
    private let modeControl = ModeToggle()
    private let modelButton = FlatButton("Default", symbol: nil)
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
            modelButton.title = (model.map { $0.capitalized } ?? "Default model") + "  ▾"
            UserDefaults.standard.set(model, forKey: "claudeModel")
        }
    }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.deep.cgColor
        model = UserDefaults.standard.string(forKey: "claudeModel")
        modelButton.title = (model.map { $0.capitalized } ?? "Default model") + "  ▾"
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
        newButton.toolTip = "New conversation"
        modeControl.onChange = { [weak self] mode in
            UserDefaults.standard.set(mode.rawValue, forKey: "agentMode")
            self?.composer.placeholder = mode == .ask ? "Ask about this project…" : "Describe a change…"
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
        for (title, value) in [("Default", nil), ("Opus", "opus"), ("Sonnet", "sonnet"), ("Haiku", "haiku")] as [(String, String?)] {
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
        sessionLabel.stringValue = "New conversation"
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
            showFailure("The claude command was not found. Install Claude Code (https://claude.com/claude-code), then reopen Apus.")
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
        append(NSAttributedString(string: "Thinking…\n", attributes: [.font: Theme.serifItalic(13), .foregroundColor: Theme.faint, .paragraphStyle: style, .init("apus.thinking"): true]))
        onStatus?("Claude is thinking…")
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
            if streamStart == nil { onStatus?("Claude is thinking…") }
        case .textDelta(let text):
            removeThinking()
            if streamStart == nil {
                streamStart = storage.length
                streamText = ""
            }
            streamText += text
            scheduleRender()
            onStatus?("Claude is writing…")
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
            sessionLabel.stringValue = "\(turns) turn\(turns == 1 ? "" : "s"), resumable"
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

/// Ask / Edit の切り替え。Claude にファイルを書き換えさせるかどうか
final class ModeToggle: NSView {
    var mode: AgentMode = .edit { didSet { needsDisplay = true; onChange?(mode) } }
    var onChange: ((AgentMode) -> Void)?
    override var intrinsicContentSize: NSSize { NSSize(width: 92, height: 24) }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = "Ask: Claude only reads. Edit: Claude may change files in this project and run swift build/test."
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
        for (index, title) in ["Ask", "Edit"].enumerated() {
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
    private let hint = label("⏎ send   ⇧⏎ new line", font: Theme.ui(10.5), color: Theme.faint)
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
            hint.stringValue = isRunning ? "⌘. stop" : "⏎ send   ⇧⏎ new line"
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
        textView.placeholder = "Describe a change…"
        textView.setAccessibilityLabel("Message Claude")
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
        sendButton.toolTip = "Send (⏎)"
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

/// Claude が変えたファイルの数と行数。押すと確認画面を開く
final class ChangesBar: NSView {
    var changes: [ProjectSnapshot.Change] = [] { didSet { needsDisplay = true } }
    var onReview: (() -> Void)?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        toolTip = "Review changes (⇧⌘D)"
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard !changes.isEmpty else { return }
        Theme.dawn.withAlphaComponent(0.07).setFill()
        bounds.fill()
        Theme.dawn.withAlphaComponent(0.25).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        var added = 0
        var removed = 0
        for change in changes {
            let stats = LineDiff.stats(LineDiff.diff(old: change.before, new: change.after))
            added += stats.added
            removed += stats.removed
        }
        let count = changes.count
        let title = "\(count) file\(count == 1 ? "" : "s") changed" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12, .medium), .foregroundColor: Theme.text]
        let y = (bounds.height - 15) / 2
        title.draw(at: NSPoint(x: 18, y: y), withAttributes: attrs)
        var x = 18 + title.size(withAttributes: attrs).width + 12
        let plus = "+\(added)" as NSString
        let plusAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(11.5, .medium), .foregroundColor: Theme.ok]
        plus.draw(at: NSPoint(x: x, y: y + 0.5), withAttributes: plusAttrs)
        x += plus.size(withAttributes: plusAttrs).width + 8
        let minus = "−\(removed)" as NSString
        minus.draw(at: NSPoint(x: x, y: y + 0.5), withAttributes: [.font: Theme.mono(11.5, .medium), .foregroundColor: Theme.error])
        let review = "Review" as NSString
        let reviewAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12, .semibold), .foregroundColor: Theme.dawn]
        let size = review.size(withAttributes: reviewAttrs)
        review.draw(at: NSPoint(x: bounds.width - size.width - 18, y: y), withAttributes: reviewAttrs)
    }

    override func mouseDown(with event: NSEvent) { if !changes.isEmpty { onReview?() } }
    override func resetCursorRects() { if !changes.isEmpty { addCursorRect(bounds, cursor: .pointingHand) } }
}

/// まだ何も聞いていないときの面。最初の一言の例を出す
final class AgentEmptyState: NSView {
    var onSuggestion: ((String) -> Void)?
    private var rows: [(String, NSRect)] = []
    private var hover: Int? { didSet { if hover != oldValue { needsDisplay = true } } }
    private let suggestions = [
        "Explain how this project is structured",
        "Find and fix the build errors",
        "Write tests for the open file",
        "Refactor the selection to use async/await",
    ]
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let width = bounds.width - 40
        let intro = "Claude reads your project, edits files, and runs swift build. Every change lands here as a diff you can keep or revert." as NSString
        let introStyle = NSMutableParagraphStyle()
        introStyle.lineHeightMultiple = 1.3
        let introAttrs: [NSAttributedString.Key: Any] = [.font: Theme.serif(14), .foregroundColor: Theme.muted, .paragraphStyle: introStyle]
        let introRect = intro.boundingRect(with: NSSize(width: width, height: 200), options: [.usesLineFragmentOrigin], attributes: introAttrs)
        var y: CGFloat = 26
        intro.draw(with: NSRect(x: 20, y: y, width: width, height: introRect.height), options: [.usesLineFragmentOrigin], attributes: introAttrs)
        y += introRect.height + 22
        rows = []
        for (index, text) in suggestions.enumerated() {
            let rect = NSRect(x: 12, y: y, width: bounds.width - 24, height: 30)
            rows.append((text, rect))
            if hover == index {
                Theme.hover.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            }
            let attrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12.5), .foregroundColor: hover == index ? Theme.text : Theme.muted]
            (text as NSString).draw(at: NSPoint(x: rect.minX + 8, y: rect.minY + 7), withAttributes: attrs)
            y += 30
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hover = rows.firstIndex { $0.1.contains(point) }
    }
    override func mouseExited(with event: NSEvent) { hover = nil }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let row = rows.first(where: { $0.1.contains(point) }) { onSuggestion?(row.0) }
    }
}
