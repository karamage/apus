import AppKit
import ApusCore

// Workspace
extension MainWindowController {
    func openWorkspace(_ url: URL) {
        saveWorkspaceSession()
        workspace?.close()
        navHistory = NavigationHistory()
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
            self?.statusBar.changeCount = workspace.git.files.count
            self?.sidebar.refreshStatus()
            self?.sourceControl?.reload()
        }
        workspace.onLineMarksChanged = { [weak self] document in
            if self?.editor.document === document { self?.editor.gutter.needsDisplay = true }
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
            self.refreshProblems()
        }
        workspace.onExternalReload = { [weak self] document in
            guard let self, self.editor.document === document else { return }
            self.editor.textView.needsDisplay = true
            self.editor.gutter.needsDisplay = true
        }
        onWorkspaceOpened?(workspace.root)

        // 前回開いていたタブを復元する（スナップショット起動時を除く）
        if ProcessInfo.processInfo.environment["APUS_SNAPSHOT"] == nil, restoreWorkspaceSession(workspace) {
            // 復元済み
        } else {
            // 最初に開くファイル。README より、パッケージの入口を優先する
            let candidates = ["Sources/main.swift", "Package.swift", "README.md"]
            if let first = candidates.map({ workspace.root.appendingPathComponent($0) }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                open(first)
            }
        }
        refreshProblems()
        window?.makeKeyAndOrderFront(nil)
    }

    private func saveWorkspaceSession() {
        guard let workspace, ProcessInfo.processInfo.environment["APUS_SNAPSHOT"] == nil else { return }
        let tabs = editor.tabs.map { workspace.relativePath($0.url) }
        let active = editor.document.map { workspace.relativePath($0.url) } ?? ""
        UserDefaults.standard.set(tabs, forKey: "openTabs:\(workspace.root.path)")
        UserDefaults.standard.set(active, forKey: "activeTab:\(workspace.root.path)")
    }

    private func restoreWorkspaceSession(_ workspace: Workspace) -> Bool {
        guard let saved = UserDefaults.standard.stringArray(forKey: "openTabs:\(workspace.root.path)"), !saved.isEmpty else {
            return false
        }
        let existing = saved
            .map { workspace.root.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return false }
        suppressingNavRecord = true
        defer { suppressingNavRecord = false }
        for url in existing { open(url) }
        if let active = UserDefaults.standard.string(forKey: "activeTab:\(workspace.root.path)"), !active.isEmpty {
            let activeURL = workspace.root.appendingPathComponent(active)
            if FileManager.default.fileExists(atPath: activeURL.path) { open(activeURL) }
        }
        return true
    }

    func currentNavLocation() -> NavLocation? {
        guard let document = editor.document else { return nil }
        let pos = document.position(at: editor.textView.selectedRange().location)
        return NavLocation(url: document.url, line: pos.line, column: pos.character)
    }

    func recordNavLocation() {
        guard !suppressingNavRecord, let current = currentNavLocation() else { return }
        navHistory.record(current)
    }

    func open(_ url: URL, line: Int? = nil, column: Int = 0) {
        guard let workspace else { return }
        var target = url
        if !url.path.hasPrefix("/") { target = workspace.root.appendingPathComponent(url.path) }
        recordNavLocation()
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
        saveWorkspaceSession()
    }

    func activeDocumentChanged(_ document: Document?) {
        guard workspace != nil else { return }
        if let document {
            sidebar.reveal(document.url)
            statusBar.language = document.isSwift ? "Swift" : document.url.pathExtension.uppercased()
        } else {
            titleStrip.pathLabel.stringValue = ""
            statusBar.language = ""
        }
        updatePosition()
        saveWorkspaceSession()
    }

    func updateBreadcrumb() {
        guard let workspace, let document = editor.document else {
            titleStrip.pathLabel.stringValue = ""
            return
        }
        let relative = workspace.relativePath(document.url)
        let directory = (relative as NSString).deletingLastPathComponent
        var parts: [String] = []
        if !directory.isEmpty {
            parts.append(contentsOf: directory.split(separator: "/").map(String.init))
        }
        parts.append(document.name)
        if document.isSwift {
            let enclosing = document.enclosingSymbols(at: editor.textView.selectedRange().location)
            for sym in enclosing { parts.append(sym.name) }
        }
        titleStrip.pathLabel.stringValue = parts.joined(separator: "  ›  ")
    }

    func updatePosition() {
        guard let document = editor.document else {
            statusBar.position = ""
            agentPanel.refreshActiveContextLabel()
            return
        }
        let range = editor.textView.selectedRange()
        let position = document.position(at: range.location)
        var text = L("Ln {0}, Col {1}", position.line + 1, position.character + 1)
        if range.length > 0 { text += L("  ({0} selected)", range.length) }
        statusBar.position = text
        updateBreadcrumb()
        agentPanel.refreshActiveContextLabel()
    }

    /// LSP の診断とビルドのエラー・警告を統合して下部パネルとステータスバーへ反映する
    func refreshProblems() {
        guard let workspace else { return }
        var items: [ConsoleView.ProblemItem] = []
        var seen = Set<String>()
        for document in workspace.documents {
            let rel = workspace.relativePath(document.url)
            for d in document.diagnostics where d.severity == .error || d.severity == .warning {
                let key = "\(document.url.path):\(d.range.start.line):\(d.message)"
                if seen.insert(key).inserted {
                    items.append(ConsoleView.ProblemItem(
                        path: document.url.path, displayPath: rel,
                        line: d.range.start.line, column: d.range.start.character,
                        severity: d.severity, message: d.message))
                }
            }
            for issue in document.buildIssues where issue.severity == .error || issue.severity == .warning {
                let line = max(0, issue.line - 1)
                let key = "\(document.url.path):\(line):\(issue.message)"
                if seen.insert(key).inserted {
                    items.append(ConsoleView.ProblemItem(
                        path: document.url.path, displayPath: rel,
                        line: line, column: max(0, issue.column - 1),
                        severity: issue.severity, message: issue.message))
                }
            }
        }
        // 開いていないファイルのビルドエラーも含める
        for issue in console.issues where issue.severity == .error || issue.severity == .warning {
            let url = URL(fileURLWithPath: issue.path).standardizedFileURL
            let line = max(0, issue.line - 1)
            let key = "\(url.path):\(line):\(issue.message)"
            if seen.insert(key).inserted {
                items.append(ConsoleView.ProblemItem(
                    path: url.path, displayPath: workspace.relativePath(url),
                    line: line, column: max(0, issue.column - 1),
                    severity: issue.severity, message: issue.message))
            }
        }
        console.setProblems(items)
        let errorCount = items.filter { $0.severity == .error }.count
        let warningCount = items.filter { $0.severity == .warning }.count
        statusBar.problems = (errorCount, warningCount)
        if console.activeTab == .problems {
            updateProblemsActions()
        }
    }

    func updateProblemsActions() {
        let errors = console.problems.filter { $0.severity == .error }
        var actions: [NSView] = []
        if !errors.isEmpty {
            let fix = FlatButton(L("Fix with Claude"), symbol: "sparkle") { [weak self] in
                guard let self else { return }
                self.fixProblemsWithClaude(errors)
            }
            fix.isProminent = true
            actions.append(fix)
        }
        let close = FlatButton("", symbol: "xmark") { [weak self] in self?.showConsole(false) }
        close.toolTip = L("Hide output (⌘J)")
        actions.append(close)
        console.setActions(actions)
    }

    func windowWillClose(_ notification: Notification) {
        saveWorkspaceSession()
        build?.terminate()
        inlineRun?.cancel()
        agent?.cancel()
        workspace?.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let workspace, workspace.documents.contains(where: \.isDirty) else { return true }
        let alert = NSAlert()
        alert.messageText = L("Save changes before closing?")
        alert.informativeText = L("Some files in {0} have unsaved changes.", workspace.name)
        alert.addButton(withTitle: L("Save All"))
        alert.addButton(withTitle: L("Cancel"))
        alert.addButton(withTitle: L("Don’t Save"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            workspace.saveAll()
            return true
        case .alertSecondButtonReturn: return false
        default: return true
        }
    }
}
