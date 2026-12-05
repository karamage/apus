import AppKit
import ApusCore

/// 1 つのウィンドウ = 1 つのフォルダ。
/// 役割ごとの処理は MainWindowController+*.swift の extension に分けてある
final class MainWindowController: NSWindowController, NSWindowDelegate, NSSplitViewDelegate {
    let root = RootView()
    let horizon = HorizonView()
    let titleStrip = TitleStrip()
    let statusBar = StatusBar()
    let mainSplit = ThinSplitView()
    let centerSplit = ThinSplitView()
    let sidebar = SidebarView()
    let editor = EditorView()
    let console = ConsoleView()
    let agentPanel = AgentPanel()
    var welcome: WelcomeView?
    var palette: CommandPalette?
    var review: ChangeReview?
    var sourceControl: SourceControl?
    var searchOverlay: SearchOverlay?
    var inlinePrompt: InlinePrompt?
    var inlineRun: ClaudeRun?
    var pendingInlineReplacement: (document: Document, range: NSRange, original: String, code: String)?
    var navHistory = NavigationHistory()
    var suppressingNavRecord = false

    var workspace: Workspace?
    var agent: AgentSession?
    var build: StreamingProcess?
    var buildStarted = Date()
    var recentFiles: [String] = []
    var runButton: FlatButton!
    var buildButton: FlatButton!
    var testButton: FlatButton!
    var agentBusy = false
    var lastSidebarWidth: CGFloat = 240
    var lastAgentWidth: CGFloat = 380
    var lastConsoleHeight: CGFloat = 200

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

    func buildLayout() {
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
        runButton = FlatButton(L("Run"), symbol: "play.fill") { [weak self] in self?.runAction(.run) }
        runButton.toolTip = L("Run (⌘R)")
        buildButton = FlatButton("", symbol: "hammer") { [weak self] in self?.runAction(.build) }
        buildButton.toolTip = L("Build (⌘B)")
        testButton = FlatButton("", symbol: "checkmark.diamond") { [weak self] in self?.runAction(.test) }
        testButton.toolTip = L("Test (⌘U)")
        let searchButton = FlatButton("", symbol: "magnifyingglass") { [weak self] in self?.findInProject(nil) }
        searchButton.toolTip = L("Find in Project (⇧⌘F)")
        let sidebarToggle = FlatButton("", symbol: "sidebar.left") { [weak self] in self?.toggleSidebar(nil) }
        sidebarToggle.toolTip = L("Files (⌘0)")
        let consoleToggle = FlatButton("", symbol: "rectangle.bottomthird.inset.filled") { [weak self] in self?.toggleConsole(nil) }
        consoleToggle.toolTip = L("Output (⌘J)")
        let agentToggle = FlatButton("Claude", symbol: "sparkle") { [weak self] in self?.toggleAgent(nil) }
        agentToggle.toolTip = "Claude (⌘L)"
        let gap = NSView()
        gap.widthAnchor.constraint(equalToConstant: 14).isActive = true
        for view in [buildButton!, testButton!, runButton!, gap, searchButton, sidebarToggle, consoleToggle, agentToggle] as [NSView] {
            titleStrip.stack.addArrangedSubview(view)
        }

        // 部品のつなぎ
        sidebar.onOpen = { [weak self] url in self?.open(url) }
        sidebar.onAttachToClaude = { [weak self] url in self?.attachFileToClaude(url) }
        sidebar.onStatusMessage = { [weak self] msg in self?.statusBar.activity = msg }
        editor.onActiveDocumentChanged = { [weak self] document in self?.activeDocumentChanged(document) }
        editor.onSelectionChanged = { [weak self] in self?.updatePosition() }
        editor.onVimStatusChanged = { [weak self] text, active in self?.statusBar.vim = (text, active) }
        editor.onInlineAI = { [weak self] document, range in self?.showInlinePrompt(document, range) }
        editor.onAskAboutSelection = { [weak self] document, range in self?.askClaudeAboutSelection(document, range) }
        editor.onFixDiagnostic = { [weak self] document, line, message in self?.fixSingleDiagnostic(document: document, line: line, message: message) }
        editor.onOpenLocation = { [weak self] url, position in self?.open(url, line: position.line, column: position.character) }
        editor.onReferencesFound = { [weak self] symbol, locations in self?.showReferences(symbol: symbol, locations: locations) }
        editor.onRenameApplied = { [weak self] _ in self?.workspace?.refreshGit() }
        editor.onStatusMessage = { [weak self] msg in self?.statusBar.activity = msg }
        editor.onAttachFileToClaude = { [weak self] url in self?.attachFileToClaude(url) }
        console.onOpenIssue = { [weak self] issue in self?.open(URL(fileURLWithPath: issue.path), line: issue.line - 1, column: issue.column - 1) }
        console.onOpenProblem = { [weak self] item in self?.open(URL(fileURLWithPath: item.path), line: item.line, column: item.column) }
        console.onFixProblems = { [weak self] items in self?.fixProblemsWithClaude(items) }
        statusBar.onProblemsClicked = { [weak self] in self?.showProblems(nil) }
        statusBar.onBranchClicked = { [weak self] in self?.showSourceControl(nil) }
        agentPanel.onBusy = { [weak self] busy in
            self?.agentBusy = busy
            self?.updateHorizon()
        }
        agentPanel.onStatus = { [weak self] status in self?.statusBar.activity = status }
        agentPanel.onOpenFile = { [weak self] path, line in self?.open(URL(fileURLWithPath: path), line: line) }
        agentPanel.onInsertCode = { [weak self] code in self?.insertCodeFromAgent(code) }
        agentPanel.onBeforeSend = { [weak self] mode in
            guard let self, mode == .edit else { return }
            self.workspace?.saveAll()
            self.editor.refreshTabs()
        }
        agentPanel.onReviewChanges = { [weak self] in self?.reviewChanges(nil) }
        agentPanel.contextProvider = { [weak self] in self?.agentContext() ?? (nil, "") }
        agentPanel.filesProvider = { [weak self] in self?.workspace?.files ?? [] }
        agentPanel.attachmentContextProvider = { [weak self] attachments in self?.buildAttachmentContext(attachments) }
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

    func applyInitialSplit() {
        mainSplit.layoutSubtreeIfNeeded()
        mainSplit.setPosition(240, ofDividerAt: 0)
        mainSplit.setPosition(mainSplit.bounds.width - 380, ofDividerAt: 1)
        centerSplit.layoutSubtreeIfNeeded()
        console.isHidden = true
        centerSplit.adjustSubviews()
    }
}
