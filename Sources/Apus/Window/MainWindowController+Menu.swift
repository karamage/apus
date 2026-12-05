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
        case #selector(showSourceControl(_:)), #selector(gitPull(_:)), #selector(gitPush(_:)): return workspace?.repository != nil
        case #selector(compareWithHead(_:)): return workspace?.repository != nil && editor.document != nil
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
            PaletteCommand("Build", "ビルド", key: "⌘B") { [weak self] in self?.runAction(.build) },
            PaletteCommand("Run", "実行", key: "⌘R") { [weak self] in self?.runAction(.run) },
            PaletteCommand("Test", "テスト", key: "⌘U") { [weak self] in self?.runAction(.test) },
            PaletteCommand("Clean build folder", "ビルドフォルダをクリーン", key: "") { [weak self] in self?.runAction(.clean) },
            PaletteCommand("Ask Claude", "Claude に聞く", key: "⌘L") { [weak self] in self?.showAgent(true) },
            PaletteCommand("Rewrite selection with Claude", "選択範囲を Claude で書き換え", key: "⌘K") { [weak self] in self?.editor.inlineAI() },
            PaletteCommand("New conversation with Claude", "Claude と新しい会話", key: "⇧⌘L") { [weak self] in self?.newConversation(nil) },
            PaletteCommand("Review changes by Claude", "Claude の変更をレビュー", key: "⇧⌘D") { [weak self] in self?.reviewChanges(nil) },
            PaletteCommand("Show source control changes", "ソース管理の変更を表示", key: "⌃⇧G") { [weak self] in self?.showSourceControl(nil) },
            PaletteCommand("Compare file with HEAD", "ファイルを HEAD と比較", key: "") { [weak self] in self?.compareWithHead(nil) },
            PaletteCommand("Git pull", "Git pull", key: "") { [weak self] in self?.gitPull(nil) },
            PaletteCommand("Git push", "Git push", key: "") { [weak self] in self?.gitPush(nil) },
            PaletteCommand("Go to definition", "定義へ移動", key: "⌘-click") { [weak self] in self?.editor.goToDefinition() },
            PaletteCommand("Toggle comment", "コメントの切り替え", key: "⌘/") { [weak self] in self?.editor.textView.toggleComment() },
            PaletteCommand("Show or hide files", "ファイルの表示/非表示", key: "⌘0") { [weak self] in self?.toggleSidebar(nil) },
            PaletteCommand("Show or hide output", "出力の表示/非表示", key: "⌘J") { [weak self] in self?.toggleConsole(nil) },
            PaletteCommand("Save all", "すべてを保存", key: "⌥⌘S") { [weak self] in self?.saveAllDocuments(nil) },
            PaletteCommand("Reveal in Finder", "Finder に表示", key: "") { [weak self] in self?.revealInFinder(nil) },
            PaletteCommand("Open in Terminal", "ターミナルで開く", key: "") { [weak self] in self?.openInTerminal(nil) },
            PaletteCommand("Make text bigger", "文字を大きく", key: "⌘+") { [weak self] in self?.biggerFont(nil) },
            PaletteCommand("Make text smaller", "文字を小さく", key: "⌘−") { [weak self] in self?.smallerFont(nil) },
            PaletteCommand("Open folder…", "フォルダを開く…", key: "⌘O") { [weak self] in self?.openFolderPanel() },
            PaletteCommand("Toggle Vim mode", "Vim モードの切り替え", key: "") { VimSetting.toggle() },
        ]
    }
}
