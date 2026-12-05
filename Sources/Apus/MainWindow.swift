import AppKit
import ApusCore

/// 区切り線を 1px の罫線として描く分割ビュー
final class ThinSplitView: NSSplitView {
    override var dividerThickness: CGFloat { 1 }
    override var dividerColor: NSColor { Theme.rule }
}

/// 1 つのウィンドウ = 1 つのフォルダ
final class MainWindowController: NSWindowController, NSWindowDelegate, NSSplitViewDelegate {
    private let root = RootView()
    private let horizon = HorizonView()
    private let titleStrip = TitleStrip()
    private let statusBar = StatusBar()
    private let mainSplit = ThinSplitView()
    private let centerSplit = ThinSplitView()
    private let sidebar = SidebarView()
    private let editor = EditorView()
    private let console = ConsoleView()
    private let agentPanel = AgentPanel()
    private var welcome: WelcomeView?
    private var palette: CommandPalette?
    private var review: ChangeReview?
    private var inlinePrompt: InlinePrompt?
    private var inlineRun: ClaudeRun?

    private(set) var workspace: Workspace?
    private var agent: AgentSession?
    private var build: StreamingProcess?
    private var buildStarted = Date()
    private var recentFiles: [String] = []
    private var runButton: FlatButton!
    private var buildButton: FlatButton!
    private var testButton: FlatButton!
    private var agentBusy = false
    private var lastSidebarWidth: CGFloat = 240
    private var lastAgentWidth: CGFloat = 380
    private var lastConsoleHeight: CGFloat = 200

    var onWorkspaceOpened: ((URL) -> Void)?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1360, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = false
        window.backgroundColor = Theme.deep
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 760, height: 480)
        window.tabbingMode = .disallowed
        window.setFrameAutosaveName("ApusMainWindow")
        window.center()
        super.init(window: window)
        window.delegate = self
        window.contentView = root
        buildLayout()
        showWelcome()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    private func buildLayout() {
        for view in [titleStrip, mainSplit, statusBar, horizon] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            horizon.topAnchor.constraint(equalTo: root.topAnchor),
            horizon.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            horizon.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            horizon.heightAnchor.constraint(equalToConstant: 2),
            titleStrip.topAnchor.constraint(equalTo: root.topAnchor),
            titleStrip.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            titleStrip.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            titleStrip.heightAnchor.constraint(equalToConstant: 40),
            mainSplit.topAnchor.constraint(equalTo: titleStrip.bottomAnchor),
            mainSplit.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            mainSplit.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            mainSplit.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 26),
        ])

        mainSplit.isVertical = true
        mainSplit.delegate = self
        centerSplit.isVertical = false
        centerSplit.delegate = self
        centerSplit.addArrangedSubview(editor)
        centerSplit.addArrangedSubview(console)
        mainSplit.addArrangedSubview(sidebar)
        mainSplit.addArrangedSubview(centerSplit)
        mainSplit.addArrangedSubview(agentPanel)
        mainSplit.setHoldingPriority(.defaultLow - 1, forSubviewAt: 1)
        mainSplit.setHoldingPriority(.defaultLow + 10, forSubviewAt: 0)
        mainSplit.setHoldingPriority(.defaultLow + 5, forSubviewAt: 2)
        centerSplit.setHoldingPriority(.defaultLow - 1, forSubviewAt: 0)
        centerSplit.setHoldingPriority(.defaultLow + 10, forSubviewAt: 1)

        // タイトル行の操作
        runButton = FlatButton("Run", symbol: "play.fill") { [weak self] in self?.runAction(.run) }
        runButton.toolTip = "Run (⌘R)"
        buildButton = FlatButton("", symbol: "hammer") { [weak self] in self?.runAction(.build) }
        buildButton.toolTip = "Build (⌘B)"
        testButton = FlatButton("", symbol: "checkmark.diamond") { [weak self] in self?.runAction(.test) }
        testButton.toolTip = "Test (⌘U)"
        let sidebarToggle = FlatButton("", symbol: "sidebar.left") { [weak self] in self?.toggleSidebar(nil) }
        sidebarToggle.toolTip = "Files (⌘0)"
        let consoleToggle = FlatButton("", symbol: "rectangle.bottomthird.inset.filled") { [weak self] in self?.toggleConsole(nil) }
        consoleToggle.toolTip = "Output (⌘J)"
        let agentToggle = FlatButton("Claude", symbol: "sparkle") { [weak self] in self?.toggleAgent(nil) }
        agentToggle.toolTip = "Claude (⌘L)"
        let gap = NSView()
        gap.widthAnchor.constraint(equalToConstant: 14).isActive = true
        for view in [buildButton!, testButton!, runButton!, gap, sidebarToggle, consoleToggle, agentToggle] as [NSView] {
            titleStrip.stack.addArrangedSubview(view)
        }

        // 部品のつなぎ
        sidebar.onOpen = { [weak self] url in self?.open(url) }
        editor.onActiveDocumentChanged = { [weak self] document in self?.activeDocumentChanged(document) }
        editor.onSelectionChanged = { [weak self] in self?.updatePosition() }
        editor.onInlineAI = { [weak self] document, range in self?.showInlinePrompt(document, range) }
        editor.onOpenLocation = { [weak self] url, position in self?.open(url, line: position.line, column: position.character) }
        console.onOpenIssue = { [weak self] issue in self?.open(URL(fileURLWithPath: issue.path), line: issue.line - 1, column: issue.column - 1) }
        statusBar.onProblemsClicked = { [weak self] in self?.showConsole(true) }
        agentPanel.onBusy = { [weak self] busy in
            self?.agentBusy = busy
            self?.updateHorizon()
        }
        agentPanel.onStatus = { [weak self] status in self?.statusBar.activity = status }
        agentPanel.onOpenFile = { [weak self] path, line in self?.open(URL(fileURLWithPath: path), line: line) }
        agentPanel.onReviewChanges = { [weak self] in self?.reviewChanges(nil) }
        agentPanel.contextProvider = { [weak self] in self?.agentContext() ?? (nil, "") }
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        if splitView === mainSplit { return index == 0 ? 160 : proposed }
        return 120
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        if splitView === mainSplit {
            if index == 0 { return 480 }
            return splitView.bounds.width - 300
        }
        return splitView.bounds.height - 80
    }

    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        subview === sidebar || subview === agentPanel || subview === console
    }

    private func applyInitialSplit() {
        mainSplit.layoutSubtreeIfNeeded()
        mainSplit.setPosition(240, ofDividerAt: 0)
        mainSplit.setPosition(mainSplit.bounds.width - 380, ofDividerAt: 1)
        centerSplit.layoutSubtreeIfNeeded()
        console.isHidden = true
        centerSplit.adjustSubviews()
    }

    // MARK: Welcome

    private func showWelcome() {
        let view = WelcomeView()
        view.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(view, positioned: .below, relativeTo: horizon)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: root.topAnchor),
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view.onOpenFolder = { [weak self] in self?.openFolderPanel() }
        view.onNewPackage = { [weak self] in self?.newPackage(nil) }
        view.onOpenRecent = { [weak self] url in self?.openWorkspace(url) }
        view.recents = AppDelegate.recentFolders()
        welcome = view
        titleStrip.isHidden = true
        statusBar.isHidden = true
        mainSplit.isHidden = true
        // 道具が揃っているかを確かめる（数百 ms かかるので裏で）
        DispatchQueue.global(qos: .userInitiated).async {
            let swift = Toolchain.swiftVersion()
            let claude = Shell.runSync("claude", ["--version"], timeout: 8)
            let claudeVersion = claude?.stdout.split(separator: " ").first.map(String.init) ?? ""
            let lsp = Environment.which("sourcekit-lsp") != nil
            let xcode = Toolchain.hasXcode()
            DispatchQueue.main.async {
                view.toolchain = [
                    ("Swift", swift != nil, swift ?? "not found"),
                    ("Claude Code", claude?.exitCode == 0, claude?.exitCode == 0 ? claudeVersion : "not found"),
                    ("sourcekit-lsp", lsp, ""),
                    ("Xcode", xcode, xcode ? "found, used for iOS targets" : "not needed"),
                ]
            }
        }
    }

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        panel.message = "Choose a Swift package, an Xcode project folder, or any folder of Swift files."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openWorkspace(url)
    }

    @objc func newPackage(_ sender: Any?) {
        let panel = NSSavePanel()
        panel.title = "New Swift Package"
        panel.prompt = "Create"
        panel.nameFieldStringValue = "MyPackage"
        panel.message = "Apus runs swift package init in a new folder with this name."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        let result = Shell.runSync("swift", ["package", "init", "--type", "executable"], cwd: url.path, timeout: 30)
        if result?.exitCode != 0 {
            let alert = NSAlert()
            alert.messageText = "swift package init failed"
            alert.informativeText = result?.stderr ?? "The swift command was not found."
            alert.runModal()
            return
        }
        openWorkspace(url)
        open(url.appendingPathComponent("Sources/main.swift"))
    }

    // MARK: Workspace

    func openWorkspace(_ url: URL) {
        workspace?.close()
        let workspace = Workspace(root: url)
        self.workspace = workspace
        let session = AgentSession(root: workspace.root)
        agent = session
        agentPanel.session = session
        agentPanel.newConversation()
        editor.workspace = workspace
        sidebar.load(workspace)
        welcome?.removeFromSuperview()
        welcome = nil
        titleStrip.isHidden = false
        statusBar.isHidden = false
        mainSplit.isHidden = false
        titleStrip.projectLabel.stringValue = workspace.name
        titleStrip.pathLabel.stringValue = ""
        window?.title = workspace.name
        window?.representedURL = workspace.root
        applyInitialSplit()
        statusBar.branch = workspace.branch
        statusBar.lspState = workspace.lspState
        recentFiles = UserDefaults.standard.stringArray(forKey: "recentFiles:\(workspace.root.path)") ?? []

        workspace.onTreeChanged = { [weak self] in self?.sidebar.reload() }
        workspace.onGitChanged = { [weak self] in
            self?.statusBar.branch = workspace.branch
            self?.sidebar.refreshStatus()
        }
        workspace.onLSPStateChanged = { [weak self] in self?.statusBar.lspState = workspace.lspState }
        workspace.onDiagnosticsChanged = { [weak self] document in
            guard let self else { return }
            if self.editor.document === document {
                self.editor.textView.needsDisplay = true
                self.editor.gutter.needsDisplay = true
            }
            self.editor.refreshTabs()
            self.sidebar.refreshStatus()
            self.statusBar.problems = workspace.problemCounts
        }
        workspace.onExternalReload = { [weak self] document in
            guard let self, self.editor.document === document else { return }
            self.editor.textView.needsDisplay = true
            self.editor.gutter.needsDisplay = true
        }
        onWorkspaceOpened?(workspace.root)

        // 最初に開くファイル。README より、パッケージの入口を優先する
        let candidates = ["Sources/main.swift", "Package.swift", "README.md"]
        if let first = candidates.map({ workspace.root.appendingPathComponent($0) }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            open(first)
        }
        window?.makeKeyAndOrderFront(nil)
    }

    func open(_ url: URL, line: Int? = nil, column: Int = 0) {
        guard let workspace else { return }
        var target = url
        if !url.path.hasPrefix("/") { target = workspace.root.appendingPathComponent(url.path) }
        guard let document = workspace.open(target) else {
            NSWorkspace.shared.open(target)
            return
        }
        editor.show(document)
        if let line { editor.reveal(line: line, column: column) }
        let relative = workspace.relativePath(document.url)
        recentFiles.removeAll { $0 == relative }
        recentFiles.insert(relative, at: 0)
        recentFiles = Array(recentFiles.prefix(30))
        UserDefaults.standard.set(recentFiles, forKey: "recentFiles:\(workspace.root.path)")
    }

    private func activeDocumentChanged(_ document: Document?) {
        guard let workspace else { return }
        if let document {
            let relative = workspace.relativePath(document.url)
            let directory = (relative as NSString).deletingLastPathComponent
            titleStrip.pathLabel.stringValue = directory.isEmpty ? document.name : directory.replacingOccurrences(of: "/", with: "  ›  ") + "  ›  " + document.name
            sidebar.reveal(document.url)
            statusBar.language = document.isSwift ? "Swift" : document.url.pathExtension.uppercased()
        } else {
            titleStrip.pathLabel.stringValue = ""
            statusBar.language = ""
        }
        updatePosition()
    }

    private func updatePosition() {
        guard let document = editor.document else {
            statusBar.position = ""
            return
        }
        let range = editor.textView.selectedRange()
        let position = document.position(at: range.location)
        var text = "Ln \(position.line + 1), Col \(position.character + 1)"
        if range.length > 0 { text += "  (\(range.length) selected)" }
        statusBar.position = text
    }

    func windowWillClose(_ notification: Notification) {
        build?.terminate()
        inlineRun?.cancel()
        agent?.cancel()
        workspace?.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let workspace, workspace.documents.contains(where: \.isDirty) else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes before closing?"
        alert.informativeText = "Some files in \(workspace.name) have unsaved changes."
        alert.addButton(withTitle: "Save All")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don’t Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            workspace.saveAll()
            return true
        case .alertSecondButtonReturn: return false
        default: return true
        }
    }

    // MARK: Build & run

    private func runAction(_ action: BuildAction) {
        guard let workspace else { return }
        if build?.isRunning == true {
            build?.terminate()
            if action == .run, runButton.symbol == "stop.fill" { return }
        }
        workspace.saveAll()
        editor.refreshTabs()
        var planned = BuildPlanner.command(for: action, kind: workspace.kind, activeFile: editor.document?.url, scheme: workspace.scheme)
        // iOS アプリの Run は、シミュレータでビルドして入れて起動するまでを 1 本で行う
        if action == .run, workspace.targetsIOS, let scheme = workspace.scheme {
            switch workspace.kind {
            case .xcodeProject(let url), .xcodeWorkspace(let url):
                planned = BuildCommand(executable: "/bin/sh", arguments: ["-c", XcodeProject.simulatorRunScript(container: url, scheme: scheme)], usesXcode: true)
            default: break
            }
        } else if workspace.targetsIOS, action == .build || action == .test, var command = planned {
            // build は機種を問わない。test は実際に動かすので、具体的なシミュレータを選ぶ
            var destination = "generic/platform=iOS Simulator"
            if action == .test,
                let list = Shell.runSync("/usr/bin/xcrun", ["simctl", "list", "devices", "available", "-j"], timeout: 15, environment: Toolchain.xcodeEnvironment)?.stdout,
                let udid = XcodeProject.preferredSimulator(fromListJSON: list) {
                destination = "id=\(udid)"
            }
            command.arguments.insert(contentsOf: ["-destination", destination], at: max(0, command.arguments.count - 1))
            planned = command
        }
        guard let command = planned else {
            showConsole(true)
            console.begin(action.title)
            console.append("Nothing to \(action.title.lowercased()) here. Open a Swift package, or a .swift file to run it as a script.", stream: .stderr)
            console.finish(code: 1, duration: 0)
            return
        }
        if command.usesXcode, !Toolchain.hasXcode() {
            showConsole(true)
            console.begin(command.display)
            console.append("This is an Xcode project. Building it needs Xcode.app installed (Apus never opens it).", stream: .stderr)
            console.append("Swift packages and scripts build with the Command Line Tools alone.", stream: .stderr)
            console.finish(code: 1, duration: 0)
            return
        }
        showConsole(true)
        console.begin(command.executable == "/bin/sh" ? "Run on iOS Simulator (\(workspace.scheme ?? ""))" : command.display)
        console.setActions([stopButton()])
        buildStarted = Date()
        workspace.applyBuildIssues([])
        statusBar.activity = action == .run ? "Running…" : "\(action.title)ing…"
        setRunning(true)
        let process = StreamingProcess(
            executable: command.executable, arguments: command.arguments, cwd: workspace.root.path,
            environment: command.usesXcode ? Toolchain.xcodeEnvironment : nil,
            onLine: { [weak self] stream, line in
                DispatchQueue.main.async { self?.console.append(line, stream: stream) }
            },
            onExit: { [weak self] code in
                DispatchQueue.main.async { self?.buildFinished(code: code) }
            })
        build = process
        updateHorizon()
        do {
            try process.start()
        } catch {
            console.append("Could not start \(command.executable): \(error.localizedDescription)", stream: .stderr)
            buildFinished(code: 127)
        }
    }

    private func buildFinished(code: Int32) {
        build = nil
        setRunning(false)
        console.finish(code: code, duration: Date().timeIntervalSince(buildStarted))
        workspace?.applyBuildIssues(console.issues)
        statusBar.activity = ""
        let errors = console.issues.filter { $0.severity == .error }
        var actions: [NSView] = []
        if !errors.isEmpty {
            let fix = FlatButton("Fix with Claude", symbol: "sparkle") { [weak self] in self?.fixErrorsWithClaude() }
            fix.isProminent = true
            actions.append(fix)
        }
        // フォルダを移したり複製したりすると、.build のモジュールキャッシュのパスがずれて必ず失敗する
        let output = console.textView.string
        if code != 0, output.contains("was compiled with module cache path") || output.contains("missing required module 'SwiftShims'") {
            let clean = FlatButton("Clean and rebuild", symbol: "arrow.clockwise") { [weak self] in self?.cleanAndRebuild() }
            clean.isProminent = true
            actions.insert(clean, at: 0)
            console.textView.textStorage?.append(NSAttributedString(
                string: "The build folder was made at a different path. Clean and rebuild fixes this.\n",
                attributes: [.font: Theme.ui(12), .foregroundColor: Theme.muted]))
        }
        let close = FlatButton("", symbol: "xmark") { [weak self] in self?.showConsole(false) }
        close.toolTip = "Hide output (⌘J)"
        actions.append(close)
        console.setActions(actions)
        horizon.set(code == 0 ? .success : (code == 15 || code == -15 ? .idle : .failure))
        updateHorizon()
    }

    private func cleanAndRebuild() {
        guard let workspace else { return }
        // swift package clean はキャッシュの食い違いを残すことがあるので、.build を消す
        try? FileManager.default.removeItem(at: workspace.root.appendingPathComponent(".build"))
        runAction(.build)
    }

    private func stopButton() -> FlatButton {
        let stop = FlatButton("Stop", symbol: "stop.fill") { [weak self] in self?.build?.terminate() }
        stop.keyHint = "⌘."
        return stop
    }

    private func setRunning(_ running: Bool) {
        runButton.symbol = running ? "stop.fill" : "play.fill"
        runButton.title = running ? "Stop" : "Run"
        runButton.isProminent = running
    }

    private func updateHorizon() {
        if agentBusy || inlineRun != nil {
            horizon.set(.working(Theme.dawn))
        } else if build != nil {
            horizon.set(.working(Theme.sky))
        } else if case .working = horizon.mode {
            horizon.set(.idle)
        }
    }

    private func fixErrorsWithClaude() {
        let errors = console.issues.filter { $0.severity == .error }.prefix(20)
        guard let workspace, !errors.isEmpty else { return }
        let list = errors.map { "- \(workspace.relativePath(URL(fileURLWithPath: $0.path))):\($0.line):\($0.column): \($0.message)" }.joined(separator: "\n")
        showAgent(true)
        agentPanel.prefill("The build failed with these errors. Fix them, then run the build again to confirm.\n\n\(list)", send: true)
    }

    // MARK: Claude

    private func agentContext() -> (String?, String) {
        guard let workspace, let document = editor.document else { return (nil, "") }
        let relative = workspace.relativePath(document.url)
        let range = editor.textView.selectedRange()
        var context = "The user currently has \(relative) open in the editor."
        var label = relative
        if range.length > 0 {
            let first = document.line(at: range.location) + 1
            let last = document.line(at: max(range.location, NSMaxRange(range) - 1)) + 1
            context += " They selected lines \(first)–\(last)"
            label += ":\(first)–\(last)"
            if range.length < 6000 {
                let text = (document.storage.string as NSString).substring(with: range)
                context += ":\n```swift\n\(text)\n```"
            } else {
                context += "."
            }
        } else {
            context += " The cursor is on line \(document.line(at: range.location) + 1)."
        }
        if document.isDirty { context += " That file has unsaved edits; Apus saves before you run." }
        return (context, label)
    }

    private func showInlinePrompt(_ document: Document, _ range: NSRange) {
        inlinePrompt?.removeFromSuperview()
        let prompt = InlinePrompt()
        let lineRect = editor.textView.rectForLine(containing: range.location)
        let origin = editor.textView.convert(NSPoint(x: 0, y: lineRect.minY), to: editor)
        let width = min(640, editor.bounds.width - 80)
        // 対象の 1 行上に置く。上に余地が無ければ範囲の下へ
        var y = origin.y - 50
        if y < 40 {
            let lastRect = editor.textView.rectForLine(containing: max(range.location, NSMaxRange(range) - 1))
            y = editor.textView.convert(NSPoint(x: 0, y: lastRect.maxY), to: editor).y + 8
        }
        prompt.frame = NSRect(x: editor.gutter.frame.maxX + 20, y: y, width: width, height: 42)
        editor.addSubview(prompt)
        editor.mark(range)
        editor.textView.setSelectedRange(NSRange(location: range.location, length: 0))
        window?.makeFirstResponder(prompt.field)
        inlinePrompt = prompt
        prompt.onCancel = { [weak self] in self?.closeInlinePrompt() }
        prompt.onSubmit = { [weak self] instruction in self?.runInline(instruction, document: document, range: range) }
    }

    private func closeInlinePrompt() {
        inlineRun?.cancel()
        inlineRun = nil
        inlinePrompt?.removeFromSuperview()
        inlinePrompt = nil
        editor.mark(nil)
        updateHorizon()
        window?.makeFirstResponder(editor.textView)
    }

    private func runInline(_ instruction: String, document: Document, range: NSRange) {
        guard let workspace else { return }
        guard ClaudeRun.isAvailable else {
            NSSound.beep()
            return
        }
        let ns = document.storage.string as NSString
        let original = ns.substring(with: range)
        let firstLine = document.line(at: range.location)
        let contextStart = document.lineStarts[max(0, firstLine - 40)]
        let lastLine = document.line(at: NSMaxRange(range))
        let contextEndLine = min(document.lineStarts.count - 1, lastLine + 40)
        let contextEnd = contextEndLine + 1 < document.lineStarts.count ? document.lineStarts[contextEndLine + 1] : ns.length
        let surrounding = ns.substring(with: NSRange(location: contextStart, length: contextEnd - contextStart))
        let prompt = """
            Rewrite a piece of Swift code from \(workspace.relativePath(document.url)) according to the instruction.
            Reply with only the replacement code inside one ```swift block. No explanation. Keep the original indentation.

            Instruction: \(instruction)

            Surrounding code, for reference only:
            ```swift
            \(surrounding)
            ```

            Code to replace:
            ```swift
            \(original)
            ```
            """
        inlinePrompt?.setWorking(true)
        let run = ClaudeRun()
        inlineRun = run
        updateHorizon()
        var answer = ""
        run.start(
            ClaudeInvocation(prompt: prompt, mode: .ask, model: UserDefaults.standard.string(forKey: "claudeModel"), toolless: true),
            cwd: workspace.root.path,
            onEvent: { event in
                DispatchQueue.main.async { [weak self] in
                    switch event {
                    case .textComplete(let text): answer = text
                    case .finished(let result):
                        if answer.isEmpty { answer = result.text }
                        self?.applyInline(answer, original: original, document: document, range: range, failed: result.isError)
                    default: break
                    }
                }
            },
            onFailure: { message in
                DispatchQueue.main.async { [weak self] in
                    self?.closeInlinePrompt()
                    self?.statusBar.activity = message == "Stopped." ? "" : "Claude: \(message.prefix(120))"
                }
            })
    }

    private func applyInline(_ answer: String, original: String, document: Document, range: NSRange, failed: Bool) {
        defer { closeInlinePrompt() }
        editor.mark(nil)
        guard !failed else {
            statusBar.activity = "Claude could not rewrite the selection."
            return
        }
        var code = answer
        if let open = answer.range(of: "```") {
            let afterFence = answer[open.upperBound...]
            let bodyStart = afterFence.firstIndex(of: "\n").map { afterFence.index(after: $0) } ?? afterFence.startIndex
            let body = answer[bodyStart...]
            if let close = body.range(of: "```") { code = String(body[..<close.lowerBound]) } else { code = String(body) }
        }
        if original.hasSuffix("\n"), !code.hasSuffix("\n") { code += "\n" }
        if !original.hasSuffix("\n"), code.hasSuffix("\n") { code.removeLast() }
        // 待っている間に本文が動いていたら、元の文字列を探し直す
        let ns = document.storage.string as NSString
        var target = range
        if NSMaxRange(range) > ns.length || ns.substring(with: range) != original {
            target = ns.range(of: original)
            guard target.location != NSNotFound else {
                statusBar.activity = "The code changed while Claude was working; nothing was replaced."
                return
            }
        }
        if editor.document !== document { editor.show(document) }
        editor.textView.insertText(code, replacementRange: target)
        let inserted = NSRange(location: target.location, length: (code as NSString).length)
        editor.textView.setSelectedRange(inserted)
        editor.flash(inserted)
    }

    // MARK: Panels

    private func showConsole(_ show: Bool) {
        guard console.isHidden == show else { return }
        if show {
            console.isHidden = false
            centerSplit.adjustSubviews()
            centerSplit.setPosition(centerSplit.bounds.height - lastConsoleHeight, ofDividerAt: 0)
        } else {
            lastConsoleHeight = max(120, console.frame.height)
            console.isHidden = true
            centerSplit.adjustSubviews()
        }
    }

    private func showAgent(_ show: Bool) {
        if show {
            if agentPanel.isHidden || agentPanel.frame.width < 10 {
                agentPanel.isHidden = false
                mainSplit.adjustSubviews()
                mainSplit.setPosition(mainSplit.bounds.width - lastAgentWidth, ofDividerAt: 1)
            }
            agentPanel.focus()
        } else {
            lastAgentWidth = max(300, agentPanel.frame.width)
            agentPanel.isHidden = true
            mainSplit.adjustSubviews()
            window?.makeFirstResponder(editor.textView)
        }
    }

    @objc func toggleSidebar(_ sender: Any?) {
        guard workspace != nil else { return }
        if sidebar.isHidden || sidebar.frame.width < 10 {
            sidebar.isHidden = false
            mainSplit.adjustSubviews()
            mainSplit.setPosition(lastSidebarWidth, ofDividerAt: 0)
        } else {
            lastSidebarWidth = max(180, sidebar.frame.width)
            sidebar.isHidden = true
            mainSplit.adjustSubviews()
        }
    }

    @objc func toggleConsole(_ sender: Any?) { showConsole(console.isHidden) }

    @objc func toggleAgent(_ sender: Any?) {
        guard workspace != nil else { return }
        let visible = !agentPanel.isHidden && agentPanel.frame.width > 10
        let focused = (window?.firstResponder as? NSView)?.isDescendant(of: agentPanel) ?? false
        if visible && !focused {
            agentPanel.focus()
        } else {
            showAgent(!visible)
        }
    }

    // MARK: Menu actions

    @objc func openDocument(_ sender: Any?) { openFolderPanel() }

    @objc func saveDocument(_ sender: Any?) {
        guard let document = editor.document, let workspace else { return }
        do {
            try workspace.save(document)
        } catch {
            NSAlert(error: error).runModal()
        }
        editor.refreshTabs()
    }

    @objc func saveAllDocuments(_ sender: Any?) {
        workspace?.saveAll()
        editor.refreshTabs()
    }

    @objc func performClose(_ sender: Any?) {
        if let document = editor.document {
            editor.close(document)
        } else {
            window?.performClose(nil)
        }
    }

    @objc func quickOpen(_ sender: Any?) { presentPalette(.files) }
    @objc func commandPalette(_ sender: Any?) { presentPalette(.commands) }
    @objc func buildProject(_ sender: Any?) { runAction(.build) }
    @objc func runProject(_ sender: Any?) { runAction(.run) }
    @objc func testProject(_ sender: Any?) { runAction(.test) }
    @objc func cleanProject(_ sender: Any?) { runAction(.clean) }
    @objc func stopAll(_ sender: Any?) {
        if inlineRun != nil { closeInlinePrompt() }
        build?.terminate()
        agent?.cancel()
    }
    @objc func inlineAI(_ sender: Any?) { if workspace != nil { editor.inlineAI() } }
    @objc func goToDefinition(_ sender: Any?) { editor.goToDefinition() }
    @objc func toggleComment(_ sender: Any?) { editor.textView.toggleComment() }
    @objc func indentLines(_ sender: Any?) { editor.textView.shiftSelection(by: 1) }
    @objc func outdentLines(_ sender: Any?) { editor.textView.shiftSelection(by: -1) }
    @objc func newConversation(_ sender: Any?) {
        showAgent(true)
        agentPanel.newConversation()
    }
    @objc func reviewChanges(_ sender: Any?) {
        guard let agent, !agent.lastChanges.isEmpty else {
            NSSound.beep()
            return
        }
        review?.removeFromSuperview()
        let overlay = ChangeReview(session: agent)
        overlay.onOpen = { [weak self] path in self?.open(URL(fileURLWithPath: path)) }
        overlay.onDismiss = { [weak self] in
            self?.review = nil
            self?.window?.makeFirstResponder(self?.editor.textView)
        }
        overlay.present(in: root)
        window?.makeFirstResponder(overlay)
        review = overlay
    }

    @objc func biggerFont(_ sender: Any?) { setFontSize(Theme.codeSize + 1) }
    @objc func smallerFont(_ sender: Any?) { setFontSize(Theme.codeSize - 1) }
    @objc func resetFont(_ sender: Any?) { setFontSize(13) }

    private func setFontSize(_ size: CGFloat) {
        Theme.codeSize = max(9, min(28, size))
        UserDefaults.standard.set(Double(Theme.codeSize), forKey: "codeFontSize")
        editor.applyFontSize()
    }

    @objc func revealInFinder(_ sender: Any?) {
        guard let url = editor.document?.url ?? workspace?.root else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func openInTerminal(_ sender: Any?) {
        guard let root = workspace?.root else { return }
        NSWorkspace.shared.open([root], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), configuration: NSWorkspace.OpenConfiguration())
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(reviewChanges(_:)): return !(agent?.lastChanges.isEmpty ?? true)
        case #selector(saveDocument(_:)), #selector(toggleComment(_:)), #selector(goToDefinition(_:)), #selector(inlineAI(_:)),
            #selector(indentLines(_:)), #selector(outdentLines(_:)):
            return editor.document != nil
        case #selector(buildProject(_:)), #selector(runProject(_:)), #selector(testProject(_:)), #selector(cleanProject(_:)),
            #selector(quickOpen(_:)), #selector(commandPalette(_:)), #selector(toggleSidebar(_:)), #selector(toggleAgent(_:)),
            #selector(toggleConsole(_:)), #selector(newConversation(_:)), #selector(openInTerminal(_:)):
            return workspace != nil
        default: return true
        }
    }

    private func presentPalette(_ mode: CommandPalette.Mode) {
        guard let workspace else { return }
        palette?.removeFromSuperview()
        let overlay = CommandPalette(mode: mode)
        overlay.files = workspace.files
        overlay.recent = recentFiles
        overlay.commands = paletteCommands()
        overlay.onOpenFile = { [weak self] path in self?.open(workspace.root.appendingPathComponent(path)) }
        overlay.onGoToLine = { [weak self] line in self?.editor.reveal(line: line - 1) }
        overlay.onDismiss = { [weak self] in
            self?.palette = nil
            if self?.window?.firstResponder === self?.window { self?.window?.makeFirstResponder(self?.editor.textView) }
        }
        overlay.present(in: root)
        palette = overlay
    }

    private func paletteCommands() -> [PaletteCommand] {
        [
            PaletteCommand(title: "Build", key: "⌘B") { [weak self] in self?.runAction(.build) },
            PaletteCommand(title: "Run", key: "⌘R") { [weak self] in self?.runAction(.run) },
            PaletteCommand(title: "Test", key: "⌘U") { [weak self] in self?.runAction(.test) },
            PaletteCommand(title: "Clean build folder", key: "") { [weak self] in self?.runAction(.clean) },
            PaletteCommand(title: "Ask Claude", key: "⌘L") { [weak self] in self?.showAgent(true) },
            PaletteCommand(title: "Rewrite selection with Claude", key: "⌘K") { [weak self] in self?.editor.inlineAI() },
            PaletteCommand(title: "New conversation with Claude", key: "⇧⌘L") { [weak self] in self?.newConversation(nil) },
            PaletteCommand(title: "Review changes by Claude", key: "⇧⌘D") { [weak self] in self?.reviewChanges(nil) },
            PaletteCommand(title: "Go to definition", key: "⌘-click") { [weak self] in self?.editor.goToDefinition() },
            PaletteCommand(title: "Toggle comment", key: "⌘/") { [weak self] in self?.editor.textView.toggleComment() },
            PaletteCommand(title: "Show or hide files", key: "⌘0") { [weak self] in self?.toggleSidebar(nil) },
            PaletteCommand(title: "Show or hide output", key: "⌘J") { [weak self] in self?.toggleConsole(nil) },
            PaletteCommand(title: "Save all", key: "⌥⌘S") { [weak self] in self?.saveAllDocuments(nil) },
            PaletteCommand(title: "Reveal in Finder", key: "") { [weak self] in self?.revealInFinder(nil) },
            PaletteCommand(title: "Open in Terminal", key: "") { [weak self] in self?.openInTerminal(nil) },
            PaletteCommand(title: "Make text bigger", key: "⌘+") { [weak self] in self?.biggerFont(nil) },
            PaletteCommand(title: "Make text smaller", key: "⌘−") { [weak self] in self?.smallerFont(nil) },
            PaletteCommand(title: "Open folder…", key: "⌘O") { [weak self] in self?.openFolderPanel() },
        ]
    }

    // MARK: Snapshot (self-check)

    /// APUS_SNAPSHOT で起動したとき、画面を PNG に書き出して終了する。見た目の確認と README の画像に使う
    func runSnapshotScenario(_ env: [String: String]) {
        if let size = env["APUS_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
            window?.setContentSize(NSSize(width: size[0], height: size[1]))
        }
        if let folder = env["APUS_OPEN"] {
            openWorkspace(URL(fileURLWithPath: folder))
            for file in (env["APUS_FILES"] ?? "").split(separator: ",") {
                open(URL(fileURLWithPath: folder).appendingPathComponent(String(file)))
            }
            if let line = env["APUS_LINE"].flatMap(Int.init) { editor.reveal(line: line - 1) }
        }
        let scene = env["APUS_SCENE"] ?? ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            switch scene {
            case "palette": self.presentPalette(.files)
            case "commands": self.presentPalette(.commands)
            case "agent": self.playAgentDemo()
            case "review": self.playAgentDemo(); self.reviewChanges(nil)
            case "inline":
                if let document = self.editor.document {
                    let range = (document.storage.string as NSString).lineRange(for: NSRange(location: document.lineStarts[min(document.lineStarts.count - 1, 14)], length: 1))
                    self.showInlinePrompt(document, range)
                    self.inlinePrompt?.field.stringValue = "Make this async and throw instead of returning nil"
                }
            case "build", "run", "test":
                // Xcode プロジェクトはスキームが分かってから動かす
                let action = BuildAction(rawValue: scene) ?? .build
                self.whenSchemeReady(attempts: 240) { self.runAction(action) }
            case "live":
                // 本物の claude に頼む。端から端までの動作確認用
                if let model = env["APUS_MODEL"] { UserDefaults.standard.set(model, forKey: "claudeModel") }
                self.showAgent(true)
                self.agentPanel.prefill(env["APUS_PROMPT"] ?? "Explain this project in two sentences.", send: true)
            case "complete":
                self.typeWhenLanguageServerReady(env, attempts: 40)
            case "working":
                self.horizon.set(.working(Theme.dawn))
            default: break
            }
        }
        let delay = Double(env["APUS_DELAY"] ?? "") ?? 3.0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.capture(to: env["APUS_SNAPSHOT"]!)
            NSApp.terminate(nil)
        }
    }

    /// 実際の打鍵と同じ経路（insertText / insertNewline）で入力し、補完が出るところまで見る
    private func typeWhenLanguageServerReady(_ env: [String: String], attempts: Int) {
        guard let document = editor.document else { return }
        if workspace?.lspState != .ready, attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.typeWhenLanguageServerReady(env, attempts: attempts - 1)
            }
            return
        }
        let tv = editor.textView
        let line = Int(env["APUS_TYPE_LINE"] ?? "37") ?? 37
        let end = document.lineStarts[min(line, document.lineStarts.count - 1)] - 1
        tv.setSelectedRange(NSRange(location: end, length: 0))
        tv.insertNewline(nil)
        for ch in (env["APUS_TYPE"] ?? "if done {") { tv.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        if env["APUS_TYPE_NEWLINE"] == "1" { tv.insertNewline(nil) }
        for ch in (env["APUS_TYPE2"] ?? "") { tv.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    private func whenSchemeReady(attempts: Int, _ body: @escaping () -> Void) {
        guard let workspace else { return }
        let isXcode: Bool
        switch workspace.kind {
        case .xcodeProject, .xcodeWorkspace: isXcode = true
        default: isXcode = false
        }
        if isXcode, workspace.scheme == nil, attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.whenSchemeReady(attempts: attempts - 1, body) }
            return
        }
        body()
    }

    private func playAgentDemo() {
        guard let workspace else { return }
        showAgent(true)
        let file = editor.document?.url.path ?? workspace.root.appendingPathComponent("Sources/main.swift").path
        let name = (file as NSString).lastPathComponent
        let events: [ClaudeEvent] = [
            .started(sessionID: "demo", model: nil),
            .toolUse(id: "1", name: "Read", summary: "Read \(name)", filePath: file),
            .toolResult(id: "1", isError: false, preview: ""),
            .toolUse(id: "2", name: "Grep", summary: "Search “TaskStore”", filePath: nil),
            .toolResult(id: "2", isError: false, preview: ""),
            .textComplete("The store reloads every row on each change, which is why the list stutters. I made `TaskStore` publish a diff instead:\n\n- `apply(_:)` now returns the inserted and removed indices\n- the list animates only those rows\n\n```swift\nfunc apply(_ change: Change) -> RowDiff {\n    let before = tasks\n    tasks = change.applied(to: tasks)\n    return RowDiff(from: before, to: tasks)\n}\n```"),
            .toolUse(id: "3", name: "Edit", summary: "Edit \(name)", filePath: file),
            .toolResult(id: "3", isError: false, preview: ""),
            .toolUse(id: "4", name: "Bash", summary: "$ swift build", filePath: nil),
            .toolResult(id: "4", isError: false, preview: ""),
            .textComplete("Build passes. Review the diff to keep or revert it."),
            .finished(ClaudeResult(isError: false, text: "", sessionID: "demo", durationMs: 18_400, costUSD: 0.042, turns: 3)),
        ]
        agentPanel.playDemo(events: events, prompt: "The task list stutters when I add an item. Can you fix it?")
        // 変更の確認画面を見せるため、開いているファイルの「変更前」を作る
        if let document = editor.document {
            let after = document.storage.string
            var lines = after.components(separatedBy: "\n")
            if lines.count > 12 {
                lines.remove(at: 10)
                lines.insert("    // TODO: reload everything", at: 8)
            }
            let change = ProjectSnapshot.Change(path: workspace.relativePath(document.url), kind: .modified, before: lines.joined(separator: "\n"), after: after)
            agent?.injectDemoChanges([change])
            agentPanel.setChanges([change])
        }
    }

    private func capture(to path: String) {
        guard let view = window?.contentView else { return }
        view.layoutSubtreeIfNeeded()
        let scale = window?.backingScaleFactor ?? 2
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return }
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let cg = context.cgContext
        // 層の木をそのまま描く。cacheDisplay では CALayer で描いた部分（地平線など）が抜ける
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)
        view.layer?.render(in: cg)
        // 補完候補のような子ウィンドウも、同じ位置に重ねて描く
        if let window {
            for child in window.childWindows ?? [] where child.isVisible {
                guard let childView = child.contentView, let layer = childView.layer else { continue }
                let origin = window.convertPoint(fromScreen: child.frame.origin)
                cg.saveGState()
                cg.translateBy(x: origin.x, y: size.height - origin.y - child.frame.height)
                layer.render(in: cg)
                cg.restoreGState()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

final class RootView: NSView {
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.deep.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
}

extension AgentSession {
    func injectDemoChanges(_ changes: [ProjectSnapshot.Change]) {
        setDemoChanges(changes)
    }
}
