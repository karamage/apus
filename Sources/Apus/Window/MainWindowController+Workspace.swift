import AppKit
import ApusCore

// Workspace
extension MainWindowController {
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

    func activeDocumentChanged(_ document: Document?) {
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

    func updatePosition() {
        guard let document = editor.document else {
            statusBar.position = ""
            return
        }
        let range = editor.textView.selectedRange()
        let position = document.position(at: range.location)
        var text = L("Ln {0}, Col {1}", position.line + 1, position.character + 1)
        if range.length > 0 { text += L("  ({0} selected)", range.length) }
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
