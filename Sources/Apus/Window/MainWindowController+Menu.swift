import AppKit
import ApusCore

// Menu actions
extension MainWindowController {
    @objc func openDocument(_ sender: Any?) { openFolderPanel() }

    @objc func newFile(_ sender: Any?) {
        guard workspace != nil else { return }
        let dir = editor.document?.url.deletingLastPathComponent() ?? workspace?.root
        sidebar.promptNewFile(in: dir)
    }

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
    @objc func goToSymbol(_ sender: Any?) { presentPalette(.symbols) }

    @objc func findInProject(_ sender: Any?) {
        guard workspace != nil else { return }
        var initial = ""
        if let doc = editor.document {
            let sel = editor.textView.selectedRange()
            if sel.length > 0 && sel.length < 120 {
                let text = (doc.storage.string as NSString).substring(with: sel)
                if !text.contains("\n") { initial = text }
            }
        }
        presentSearch(initialQuery: initial)
    }

    func presentSearch(initialQuery: String = "", titleOverride: String? = nil, fixedMatches: [SearchMatch]? = nil) {
        guard let workspace else { return }
        searchOverlay?.removeFromSuperview()
        let overlay = SearchOverlay(workspace: workspace, initialQuery: initialQuery, titleOverride: titleOverride, fixedMatches: fixedMatches)
        overlay.onOpenMatch = { [weak self] path, line, column in
            self?.open(workspace.root.appendingPathComponent(path), line: line, column: column)
        }
        overlay.onAskClaude = { [weak self] query, matches in
            self?.askClaudeAboutSearch(query: query, matches: matches)
        }
        overlay.onDismiss = { [weak self] in
            self?.searchOverlay = nil
            self?.window?.makeFirstResponder(self?.editor.textView)
        }
        overlay.present(in: root)
        searchOverlay = overlay
    }

    func showReferences(symbol: String, locations: [Location]) {
        guard let workspace else { return }
        if locations.count == 1, let only = locations.first {
            open(only.uri, line: only.range.start.line, column: only.range.start.character)
            return
        }
        var cache: [String: [String]] = [:]
        let matches: [SearchMatch] = locations.map { loc in
            let rel = workspace.relativePath(loc.uri)
            let lines: [String]
            if let cached = cache[loc.uri.path] {
                lines = cached
            } else {
                let text = workspace.document(for: loc.uri)?.storage.string ?? (try? String(contentsOf: loc.uri, encoding: .utf8)) ?? ""
                lines = text.components(separatedBy: "\n")
                cache[loc.uri.path] = lines
            }
            let rawLine = lines.indices.contains(loc.range.start.line) ? lines[loc.range.start.line] : ""
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            let leadingTrim = rawLine.prefix { $0 == " " || $0 == "\t" }.count
            let len = max(1, loc.range.end.character - loc.range.start.character)
            return SearchMatch(
                path: rel, line: loc.range.start.line, column: loc.range.start.character,
                length: len, preview: trimmed,
                previewMatchLocation: max(0, loc.range.start.character - leadingTrim))
        }
        let header = symbol.isEmpty ? L("References") : L("References: {0}", symbol)
        presentSearch(titleOverride: header, fixedMatches: matches)
    }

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
    @objc func findReferences(_ sender: Any?) { editor.findReferences() }
    @objc func quickHelp(_ sender: Any?) { editor.quickHelp() }
    @objc func renameSymbol(_ sender: Any?) { editor.renameSymbol() }
    @objc func toggleComment(_ sender: Any?) { editor.textView.toggleComment() }
    @objc func indentLines(_ sender: Any?) { editor.textView.shiftSelection(by: 1) }
    @objc func outdentLines(_ sender: Any?) { editor.textView.shiftSelection(by: -1) }
    @objc func moveLinesUp(_ sender: Any?) { editor.textView.moveLines(direction: -1) }
    @objc func moveLinesDown(_ sender: Any?) { editor.textView.moveLines(direction: 1) }
    @objc func duplicateLines(_ sender: Any?) { editor.textView.duplicateLines() }
    @objc func deleteLines(_ sender: Any?) { editor.textView.deleteLines() }
    @objc func selectNextOccurrence(_ sender: Any?) { editor.textView.selectWordOrNextOccurrence() }

    @objc func navigateBack(_ sender: Any?) {
        guard let target = navHistory.back(from: currentNavLocation()) else {
            NSSound.beep()
            return
        }
        suppressingNavRecord = true
        defer { suppressingNavRecord = false }
        open(target.url, line: target.line, column: target.column)
    }

    @objc func navigateForward(_ sender: Any?) {
        guard let target = navHistory.forward(from: currentNavLocation()) else {
            NSSound.beep()
            return
        }
        suppressingNavRecord = true
        defer { suppressingNavRecord = false }
        open(target.url, line: target.line, column: target.column)
    }

    @objc func showProblems(_ sender: Any?) {
        guard workspace != nil else { return }
        refreshProblems()
        showConsole(true)
        console.selectTab(.problems)
        updateProblemsActions()
    }

    @objc func nextProblem(_ sender: Any?) { jumpProblem(direction: 1) }
    @objc func previousProblem(_ sender: Any?) { jumpProblem(direction: -1) }

    private func jumpProblem(direction: Int) {
        refreshProblems()
        let items = console.problems
        guard !items.isEmpty else {
            statusBar.activity = L("No problems detected.")
            NSSound.beep()
            return
        }
        let currentPath = editor.document?.url.path
        let currentLine = editor.document.map { $0.line(at: editor.textView.selectedRange().location) } ?? -1
        let target: ConsoleView.ProblemItem
        if let currentPath {
            let inFile = items.filter { $0.path == currentPath }.sorted { $0.line < $1.line }
            if direction > 0, let next = inFile.first(where: { $0.line > currentLine }) {
                target = next
            } else if direction < 0, let prev = inFile.last(where: { $0.line < currentLine }) {
                target = prev
            } else {
                target = direction > 0 ? items[0] : items[items.count - 1]
            }
        } else {
            target = items[0]
        }
        open(URL(fileURLWithPath: target.path), line: target.line, column: target.column)
    }

    @objc func selectPreviousTab(_ sender: Any?) { editor.selectRelativeTab(-1) }
    @objc func selectNextTab(_ sender: Any?) { editor.selectRelativeTab(1) }
    @objc func selectTabByNumber(_ sender: NSMenuItem) { editor.selectTab(at: sender.tag) }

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
        case #selector(navigateBack(_:)): return navHistory.canGoBack
        case #selector(navigateForward(_:)): return navHistory.canGoForward
        case #selector(selectPreviousTab(_:)), #selector(selectNextTab(_:)): return editor.tabs.count > 1
        case #selector(selectTabByNumber(_:)): return editor.tabs.indices.contains(item.tag)
        case #selector(saveDocument(_:)), #selector(toggleComment(_:)), #selector(goToDefinition(_:)), #selector(findReferences(_:)),
            #selector(quickHelp(_:)), #selector(renameSymbol(_:)), #selector(goToSymbol(_:)), #selector(inlineAI(_:)),
            #selector(indentLines(_:)), #selector(outdentLines(_:)), #selector(moveLinesUp(_:)), #selector(moveLinesDown(_:)),
            #selector(duplicateLines(_:)), #selector(deleteLines(_:)), #selector(selectNextOccurrence(_:)):
            return editor.document != nil
        case #selector(newFile(_:)), #selector(findInProject(_:)), #selector(showProblems(_:)),
            #selector(nextProblem(_:)), #selector(previousProblem(_:)),
            #selector(buildProject(_:)), #selector(runProject(_:)), #selector(testProject(_:)), #selector(cleanProject(_:)),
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
        overlay.symbols = editor.document?.symbols ?? []
        overlay.activeFileName = editor.document?.name ?? ""
        overlay.onOpenFile = { [weak self] path in self?.open(workspace.root.appendingPathComponent(path)) }
        overlay.onGoToLine = { [weak self] line in
            self?.recordNavLocation()
            self?.editor.reveal(line: line - 1)
        }
        overlay.onDismiss = { [weak self] in
            self?.palette = nil
            if self?.window?.firstResponder === self?.window { self?.window?.makeFirstResponder(self?.editor.textView) }
        }
        overlay.present(in: root)
        palette = overlay
    }

    func paletteCommands() -> [PaletteCommand] {
        [
            PaletteCommand("Find in project", "プロジェクト内を検索", key: "⇧⌘F") { [weak self] in self?.findInProject(nil) },
            PaletteCommand("Go to symbol in file", "ファイル内のシンボルへ移動", key: "⇧⌘O") { [weak self] in self?.goToSymbol(nil) },
            PaletteCommand("New Swift file", "新規 Swift ファイル", key: "⌘N") { [weak self] in self?.newFile(nil) },
            PaletteCommand("Build", "ビルド", key: "⌘B") { [weak self] in self?.runAction(.build) },
            PaletteCommand("Run", "実行", key: "⌘R") { [weak self] in self?.runAction(.run) },
            PaletteCommand("Test", "テスト", key: "⌘U") { [weak self] in self?.runAction(.test) },
            PaletteCommand("Clean build folder", "ビルドフォルダをクリーン", key: "") { [weak self] in self?.runAction(.clean) },
            PaletteCommand("Ask Claude", "Claude に聞く", key: "⌘L") { [weak self] in self?.showAgent(true) },
            PaletteCommand("Rewrite selection with Claude", "選択範囲を Claude で書き換え", key: "⌘K") { [weak self] in self?.editor.inlineAI() },
            PaletteCommand("New conversation with Claude", "Claude と新しい会話", key: "⇧⌘L") { [weak self] in self?.newConversation(nil) },
            PaletteCommand("Review changes by Claude", "Claude の変更をレビュー", key: "⇧⌘D") { [weak self] in self?.reviewChanges(nil) },
            PaletteCommand("Show problems", "問題一覧を表示", key: "⇧⌘M") { [weak self] in self?.showProblems(nil) },
            PaletteCommand("Next problem", "次の問題へ移動", key: "⌥⌘E") { [weak self] in self?.nextProblem(nil) },
            PaletteCommand("Previous problem", "前の問題へ移動", key: "⌥⇧⌘E") { [weak self] in self?.previousProblem(nil) },
            PaletteCommand("Show source control changes", "ソース管理の変更を表示", key: "⌃⇧G") { [weak self] in self?.showSourceControl(nil) },
            PaletteCommand("Compare file with HEAD", "ファイルを HEAD と比較", key: "") { [weak self] in self?.compareWithHead(nil) },
            PaletteCommand("Git pull", "Git pull", key: "") { [weak self] in self?.gitPull(nil) },
            PaletteCommand("Git push", "Git push", key: "") { [weak self] in self?.gitPush(nil) },
            PaletteCommand("Go to definition", "定義へ移動", key: "⌃⌘D") { [weak self] in self?.editor.goToDefinition() },
            PaletteCommand("Find references", "参照を検索", key: "⌃⌘R") { [weak self] in self?.editor.findReferences() },
            PaletteCommand("Quick help", "クイックヘルプ", key: "⌃⌘/") { [weak self] in self?.editor.quickHelp() },
            PaletteCommand("Rename symbol", "シンボル名を変更", key: "⌃⌘E") { [weak self] in self?.editor.renameSymbol() },
            PaletteCommand("Go back", "前の場所へ戻る", key: "⌃-") { [weak self] in self?.navigateBack(nil) },
            PaletteCommand("Go forward", "次の場所へ進む", key: "⌃⇧-") { [weak self] in self?.navigateForward(nil) },
            PaletteCommand("Toggle comment", "コメントの切り替え", key: "⌘/") { [weak self] in self?.editor.textView.toggleComment() },
            PaletteCommand("Move line up", "行を上へ移動", key: "⌥↑") { [weak self] in self?.editor.textView.moveLines(direction: -1) },
            PaletteCommand("Move line down", "行を下へ移動", key: "⌥↓") { [weak self] in self?.editor.textView.moveLines(direction: 1) },
            PaletteCommand("Duplicate line", "行を複製", key: "⌥⇧↓") { [weak self] in self?.editor.textView.duplicateLines() },
            PaletteCommand("Delete line", "行を削除", key: "⌃⇧K") { [weak self] in self?.editor.textView.deleteLines() },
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
