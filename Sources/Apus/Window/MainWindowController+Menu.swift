import AppKit
import ApusCore

// Menu actions
extension MainWindowController {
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

    func setFontSize(_ size: CGFloat) {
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

    func presentPalette(_ mode: CommandPalette.Mode) {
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

    func paletteCommands() -> [PaletteCommand] {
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
}
