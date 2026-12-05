import AppKit
import ApusCore

/// タブ、ガター、テキストをまとめた編集領域
final class EditorView: NSView, NSTextViewDelegate {
    let tabBar = TabBar()
    let scrollView = NSScrollView()
    let gutter = GutterView()
    let textView: CodeTextView
    let layoutManager = NSLayoutManager()
    let completion = CompletionPopup()
    let hoverPopover = HoverPopover()
    let breadcrumb = label("", font: Theme.ui(11), color: Theme.faint)
    private let emptyState = EmptyEditorView()
    private(set) var document: Document?
    weak var workspace: Workspace?
    var tabs: [Document] = [] { didSet { refreshTabs() } }

    var onActiveDocumentChanged: ((Document?) -> Void)?
    var onSelectionChanged: (() -> Void)?
    var onInlineAI: ((Document, NSRange) -> Void)?
    var onAskAboutSelection: ((Document, NSRange) -> Void)?
    var onFixDiagnostic: ((Document, Int, String) -> Void)?
    var onOpenLocation: ((URL, LSPPosition) -> Void)?
    var onReferencesFound: ((String, [Location]) -> Void)?
    var onRenameApplied: ((Int) -> Void)?
    var onStatusMessage: ((String) -> Void)?
    var onAttachFileToClaude: ((URL) -> Void)?
    var onVimStatusChanged: ((String, Bool) -> Void)?
    let vim = VimEngine()
    var vimEnabled = VimSetting.enabled
    var vimMessage: String?
    var knownPasteboardChange = -1
    private var completionTask: Task<Void, Never>?
    private var hoverTask: Task<Void, Never>?
    private var gutterWidth: NSLayoutConstraint!
    private var markedRange: NSRange?
    /// 補完スニペットのタブ移動用プレースホルダ一覧（残りの範囲）
    private var placeholders: [NSRange] = []
    private var activePlaceholderRange: NSRange?
    private var lastTextLength = 0
    var hasActivePlaceholders: Bool { !placeholders.isEmpty || activePlaceholderRange != nil }
    override var isFlipped: Bool { true }

    /// ⌘K の対象範囲に金色の下地を敷く。入力欄にフォーカスが移っても、どこが書き換わるかが見える
    func mark(_ range: NSRange?) {
        if let old = markedRange, NSMaxRange(old) <= layoutManager.textStorage?.length ?? 0 {
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: old)
        }
        markedRange = range
        if let range {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: Theme.dawn.withAlphaComponent(0.13), forCharacterRange: range)
        }
    }

    override init(frame: NSRect) {
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        layoutManager.addTextContainer(container)
        layoutManager.allowsNonContiguousLayout = true
        let placeholder = NSTextStorage()
        placeholder.addLayoutManager(layoutManager)
        textView = CodeTextView(frame: .zero, textContainer: container)
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.ink.cgColor
        configureTextView()

        tabBar.translatesAutoresizingMaskIntoConstraints = false
        gutter.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabBar)
        addSubview(gutter)
        addSubview(scrollView)
        addSubview(emptyState)
        gutter.textView = textView
        gutter.editor = self
        completion.editor = self

        gutterWidth = gutter.widthAnchor.constraint(equalToConstant: 56)
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: 34),
            gutter.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            gutter.leadingAnchor.constraint(equalTo: leadingAnchor),
            gutter.bottomAnchor.constraint(equalTo: bottomAnchor),
            gutterWidth,
            scrollView.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: gutter.trailingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            emptyState.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            emptyState.leadingAnchor.constraint(equalTo: leadingAnchor),
            emptyState.trailingAnchor.constraint(equalTo: trailingAnchor),
            emptyState.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        tabBar.onSelect = { [weak self] index in
            guard let self, self.tabs.indices.contains(index) else { return }
            self.show(self.tabs[index])
        }
        tabBar.onClose = { [weak self] index in
            guard let self, self.tabs.indices.contains(index) else { return }
            self.close(self.tabs[index])
        }
        tabBar.onCloseOthers = { [weak self] index in
            guard let self, self.tabs.indices.contains(index) else { return }
            let keep = self.tabs[index]
            for tab in self.tabs where tab !== keep { self.close(tab) }
        }
        tabBar.onCloseAll = { [weak self] in
            guard let self else { return }
            for tab in self.tabs { self.close(tab) }
        }
        tabBar.onRevealInFinder = { [weak self] index in
            guard let self, self.tabs.indices.contains(index) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([self.tabs[index].url])
        }
        tabBar.onCopyPath = { [weak self] index in
            guard let self, self.tabs.indices.contains(index), let workspace = self.workspace else { return }
            let relative = workspace.relativePath(self.tabs[index].url)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(relative, forType: .string)
            self.onStatusMessage?(L("Copied {0}", relative))
        }
        tabBar.onAttachToClaude = { [weak self] index in
            guard let self, self.tabs.indices.contains(index) else { return }
            self.onAttachFileToClaude?(self.tabs[index].url)
        }
        hoverPopover.onFixDiagnostic = { [weak self] message, line in
            guard let self, let doc = self.document else { return }
            self.onFixDiagnostic?(doc, line, message)
        }
        showEmpty(true)
        NotificationCenter.default.addObserver(self, selector: #selector(vimSettingChanged), name: VimSetting.changed, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func configureTextView() {
        textView.editor = self
        textView.delegate = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = true
        textView.backgroundColor = Theme.ink
        textView.insertionPointColor = Theme.dawn
        textView.selectedTextAttributes = [.backgroundColor: Theme.selection]
        textView.textContainerInset = NSSize(width: 6, height: 14)
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.typingAttributes = Document.baseAttributes
        textView.layoutManager?.usesFontLeading = true

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Theme.ink
        scrollView.scrollerKnobStyle = .light
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    @objc private func scrolled() {
        gutter.needsDisplay = true
        completion.hide()
        hoverPopover.hide()
    }

    private func showEmpty(_ empty: Bool) {
        emptyState.isHidden = !empty
        scrollView.isHidden = empty
        gutter.isHidden = empty
    }

    // MARK: Documents

    func show(_ document: Document) {
        if let current = self.document {
            current.selection = textView.selectedRange()
            current.scrollOrigin = scrollView.contentView.bounds.origin
        }
        if !tabs.contains(where: { $0 === document }) { tabs.append(document) }
        self.document = document
        completion.hide()
        hoverPopover.hide()
        clearPlaceholders()
        layoutManager.replaceTextStorage(document.storage)
        lastTextLength = document.storage.length
        textView.typingAttributes = Document.baseAttributes
        updateGutterWidth()
        showEmpty(false)
        let selection = NSIntersectionRange(document.selection, NSRange(location: 0, length: document.storage.length))
        textView.setSelectedRange(selection)
        scrollView.contentView.scroll(to: document.scrollOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        window?.makeFirstResponder(textView)
        resetVim()
        refreshTabs()
        textView.needsDisplay = true
        gutter.needsDisplay = true
        onActiveDocumentChanged?(document)
    }

    /// discard は :q! のとき。未保存の変更を確かめずに捨てる
    func close(_ document: Document, discard: Bool = false) {
        if document.isDirty, !discard {
            let alert = NSAlert()
            alert.messageText = L("Save changes to {0}?", document.name)
            alert.informativeText = L("Your changes will be lost if you close without saving.")
            alert.addButton(withTitle: L("Save"))
            alert.addButton(withTitle: L("Cancel"))
            alert.addButton(withTitle: L("Don’t Save"))
            let response = alert.runModal()
            if response == .alertSecondButtonReturn { return }
            if response == .alertFirstButtonReturn { try? workspace?.save(document) }
        }
        let index = tabs.firstIndex { $0 === document } ?? 0
        tabs.removeAll { $0 === document }
        workspace?.close(document)
        if self.document === document {
            self.document = nil
            if !tabs.isEmpty {
                show(tabs[min(index, tabs.count - 1)])
            } else {
                layoutManager.replaceTextStorage(NSTextStorage())
                showEmpty(true)
                updateVimAppearance()
                onActiveDocumentChanged?(nil)
            }
        }
        refreshTabs()
    }

    func refreshTabs() {
        tabBar.items = tabs.map {
            TabBar.Item(
                title: $0.name, dirty: $0.isDirty, active: $0 === document,
                hasErrors: $0.diagnostics.contains { $0.severity == .error } || $0.buildIssues.contains { $0.severity == .error })
        }
    }

    func reveal(line: Int, column: Int = 0) {
        guard let document else { return }
        let lineIndex = max(0, min(line, document.lineStarts.count - 1))
        let location = document.location(of: LSPPosition(line: lineIndex, character: column))
        textView.setSelectedRange(NSRange(location: location, length: 0))
        textView.scrollRangeToVisible(NSRange(location: location, length: 0))
        // 移った先が画面の端に張り付かないよう、少し上に余白を取る
        let rect = textView.rectForLine(containing: location)
        let visible = scrollView.contentView.bounds
        if rect.minY < visible.minY + 60 || rect.maxY > visible.maxY - 60 {
            let y = max(0, rect.midY - visible.height / 3)
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        window?.makeFirstResponder(textView)
        flash(NSRange(location: document.lineStarts[lineIndex], length: 0))
    }

    /// 場所が変わったことを、行をふっと光らせて伝える
    func flash(_ range: NSRange) {
        guard !Theme.reduceMotion else { return }
        let rect = textView.rectForLine(containing: range.location)
        let glow = CALayer()
        glow.frame = NSRect(x: 0, y: rect.minY, width: textView.bounds.width, height: max(rect.height, 18))
        glow.backgroundColor = Theme.dawn.withAlphaComponent(0.14).cgColor
        textView.wantsLayer = true
        textView.layer?.addSublayer(glow)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.9
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.isRemovedOnCompletion = false
        fade.fillMode = .forwards
        CATransaction.begin()
        CATransaction.setCompletionBlock { glow.removeFromSuperlayer() }
        glow.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    func applyFontSize() {
        for document in tabs {
            document.highlighter?.refreshAll(document.storage)
            if document.highlighter == nil {
                document.storage.addAttributes(Document.baseAttributes, range: NSRange(location: 0, length: document.storage.length))
            }
        }
        textView.typingAttributes = Document.baseAttributes
        updateGutterWidth()
        gutter.needsDisplay = true
    }

    private func updateGutterWidth() {
        let lines = document?.lineStarts.count ?? 1
        let digits = max(3, String(lines).count)
        let charWidth = ("8" as NSString).size(withAttributes: [.font: Theme.mono(max(9, Theme.codeSize - 2))]).width
        gutterWidth.constant = ceil(CGFloat(digits) * charWidth + 32)
    }

    // MARK: Text events

    func textDidChange(_ notification: Notification) {
        guard let document else { return }
        let newLength = document.storage.length
        let delta = newLength - lastTextLength
        lastTextLength = newLength
        if delta != 0, !placeholders.isEmpty {
            let caret = textView.selectedRange().location
            placeholders = placeholders.compactMap { range in
                if range.location >= caret - max(0, delta) {
                    let shifted = range.location + delta
                    guard shifted >= 0, shifted + range.length <= newLength else { return nil }
                    return NSRange(location: shifted, length: range.length)
                }
                return range
            }
        }
        let previousLines = document.lineStarts.count
        workspace?.textDidChange(document)
        if String(previousLines).count != String(document.lineStarts.count).count { updateGutterWidth() }
        gutter.needsDisplay = true
        refreshTabs()
    }

    func undoManager(for view: NSTextView) -> UndoManager? { document?.undoManager }

    func selectionChanged() {
        gutter.needsDisplay = true
        onSelectionChanged?()
    }

    func didType(_ text: String) {
        guard document?.isSwift == true, workspace?.lspState == .ready else { return }
        if text == "." {
            requestCompletion(explicit: false)
        } else if let scalar = text.unicodeScalars.first, CharacterSet.alphanumerics.contains(scalar) || text == "_" {
            if completion.isVisible {
                completion.filter(with: currentPrefix())
            } else if currentPrefix().count >= 2 {
                requestCompletion(explicit: false)
            }
        } else {
            completion.hide()
        }
    }

    func didDelete() {
        guard completion.isVisible else { return }
        let prefix = currentPrefix()
        if prefix.isEmpty { completion.hide() } else { completion.filter(with: prefix) }
    }

    func currentPrefix() -> String {
        let ns = textView.string as NSString
        var start = textView.selectedRange().location
        while start > 0 {
            let c = ns.character(at: start - 1)
            guard let scalar = Unicode.Scalar(c), CharacterSet.alphanumerics.contains(scalar) || c == 0x5F else { break }
            start -= 1
        }
        return ns.substring(with: NSRange(location: start, length: textView.selectedRange().location - start))
    }

    func requestCompletion(explicit: Bool) {
        guard let document, document.isSwift, let workspace, let lsp = workspace.lsp else { return }
        workspace.flushChanges(document)
        let caret = textView.selectedRange().location
        let position = document.position(at: caret)
        let url = document.url
        completionTask?.cancel()
        completionTask = Task { @MainActor [weak self] in
            // 打鍵が続く間は問い合わせない
            if !explicit { try? await Task.sleep(nanoseconds: 60_000_000) }
            guard !Task.isCancelled else { return }
            var items = await lsp.completion(url, at: position)
            // 開いた直後は解析が終わる前に 0 件で返ってくる。カーソルが動いていなければ一度だけ聞き直す
            if items.isEmpty, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.textView.selectedRange().location == caret else { return }
                items = await lsp.completion(url, at: position)
            }
            debugLog("completion at \(position.line):\(position.character) -> \(items.count) items")
            guard !Task.isCancelled, let self, self.document === document else { return }
            let prefix = self.currentPrefix()
            self.completion.present(items: items, prefix: prefix, in: self)
        }
    }

    func insertCompletion(_ item: CompletionItem) {
        guard let document else { return }
        clearPlaceholders()
        let prefix = currentPrefix() as NSString
        let caret = textView.selectedRange().location
        var range = NSRange(location: caret - prefix.length, length: prefix.length)
        if let replace = item.replaceRange {
            let lspRange = document.range(of: replace)
            range = NSRange(location: lspRange.location, length: caret - lspRange.location)
        }
        textView.insertText(item.insertText, replacementRange: range)
        lastTextLength = document.storage.length
        let absolutePlaceholders: [NSRange] = item.placeholders.compactMap { p in
            let loc = range.location + p.lowerBound
            let len = p.count
            guard loc >= 0, loc + len <= document.storage.length else { return nil }
            return NSRange(location: loc, length: len)
        }
        if !absolutePlaceholders.isEmpty {
            let first = absolutePlaceholders[0]
            activePlaceholderRange = first
            placeholders = Array(absolutePlaceholders.dropFirst())
            textView.setSelectedRange(first)
        } else if let offset = item.cursorOffset {
            // 最初のプレースホルダを選んだ状態にして、すぐ上書きできるようにする
            let start = range.location + offset
            let rest = (item.insertText as NSString).substring(from: offset)
            var length = 0
            for scalar in rest.utf16 {
                if scalar == 0x2C || scalar == 0x29 { break }
                length += 1
            }
            textView.setSelectedRange(NSRange(location: start, length: length))
        }
    }

    func advancePlaceholder() -> Bool {
        guard !placeholders.isEmpty, let document else {
            activePlaceholderRange = nil
            return false
        }
        let next = placeholders.removeFirst()
        guard NSMaxRange(next) <= document.storage.length else {
            clearPlaceholders()
            return false
        }
        activePlaceholderRange = next
        textView.setSelectedRange(next)
        textView.scrollRangeToVisible(next)
        return true
    }

    func clearPlaceholders() {
        placeholders.removeAll()
        activePlaceholderRange = nil
    }

    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        show(tabs[index])
    }

    func selectRelativeTab(_ delta: Int) {
        guard tabs.count > 1, let document, let current = tabs.firstIndex(where: { $0 === document }) else { return }
        let next = (current + delta + tabs.count) % tabs.count
        show(tabs[next])
    }

    func diagnosticMessage(onLine line: Int) -> (DiagnosticSeverity, String)? {
        guard let document else { return nil }
        if let d = document.diagnostics.filter({ $0.range.start.line == line }).min(by: { $0.severity < $1.severity }) {
            return (d.severity, d.message)
        }
        if let issue = document.buildIssues.filter({ $0.line - 1 == line }).min(by: { $0.severity < $1.severity }) {
            return (issue.severity, issue.message)
        }
        return nil
    }

    func requestHover(at location: Int, explicit: Bool) {
        guard let document, let window, location >= 0, location <= document.storage.length else { return }
        let line = document.line(at: location)
        let diag = diagnosticMessage(onLine: line).map { ($0.0, $0.1, line) }
        let wordRange = textView.identifierRange(at: location)
        guard wordRange.length > 0 || diag != nil else {
            if !explicit { hoverPopover.hide() }
            return
        }
        let anchor = wordRange.length > 0 ? wordRange : NSRange(location: location, length: 0)
        let screenRect = textView.firstRect(forCharacterRange: anchor, actualRange: nil)

        guard document.isSwift, let lsp = workspace?.lsp, workspace?.lspState == .ready else {
            if let diag {
                hoverPopover.show(markdown: "", diagnostic: diag, at: screenRect, in: window, range: anchor)
            }
            return
        }
        workspace?.flushChanges(document)
        let position = document.position(at: wordRange.length > 0 ? wordRange.location : location)
        hoverTask?.cancel()
        hoverTask = Task { @MainActor [weak self] in
            let markdown = await lsp.hover(document.url, at: position) ?? ""
            guard !Task.isCancelled, let self, self.document === document, let window = self.window else { return }
            if markdown.isEmpty && diag == nil {
                if explicit { self.onStatusMessage?(L("No Quick Help available here")) }
                return
            }
            self.hoverPopover.show(markdown: markdown, diagnostic: diag, at: screenRect, in: window, range: anchor)
        }
    }

    func quickHelp() {
        requestHover(at: textView.selectedRange().location, explicit: true)
    }

    func goToDefinition() {
        guard let document, let lsp = workspace?.lsp else { return }
        workspace?.flushChanges(document)
        let position = document.position(at: textView.selectedRange().location)
        Task { @MainActor [weak self] in
            guard let location = await lsp.definition(document.url, at: position) else {
                NSSound.beep()
                self?.onStatusMessage?(L("Definition not found"))
                return
            }
            self?.onOpenLocation?(location.uri, location.range.start)
        }
    }

    func findReferences() {
        guard let document, let lsp = workspace?.lsp else {
            NSSound.beep()
            return
        }
        workspace?.flushChanges(document)
        let caret = textView.selectedRange().location
        let wordRange = textView.identifierRange(at: caret)
        let symbolName = wordRange.length > 0 ? (textView.string as NSString).substring(with: wordRange) : ""
        let position = document.position(at: wordRange.length > 0 ? wordRange.location : caret)
        onStatusMessage?(L("Finding references…"))
        Task { @MainActor [weak self] in
            let locations = await lsp.references(document.url, at: position)
            guard let self else { return }
            self.onStatusMessage?("")
            guard !locations.isEmpty else {
                NSSound.beep()
                self.onStatusMessage?(L("No references found"))
                return
            }
            self.onReferencesFound?(symbolName, locations)
        }
    }

    func renameSymbol() {
        guard let document, let lsp = workspace?.lsp, let window else {
            NSSound.beep()
            return
        }
        workspace?.flushChanges(document)
        let caret = textView.selectedRange().location
        let wordRange = textView.identifierRange(at: caret)
        guard wordRange.length > 0 else {
            NSSound.beep()
            return
        }
        let currentName = (textView.string as NSString).substring(with: wordRange)
        let position = document.position(at: wordRange.location)

        let alert = NSAlert()
        alert.messageText = L("Rename Symbol")
        alert.informativeText = L("Rename “{0}” across the workspace:", currentName)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = currentName
        alert.accessoryView = field
        alert.addButton(withTitle: L("Rename"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            let newName = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard response == .alertFirstButtonReturn, !newName.isEmpty, newName != currentName else { return }
            Task { @MainActor [weak self] in
                guard let self, let workspace = self.workspace else { return }
                self.onStatusMessage?(L("Renaming…"))
                guard let edit = await lsp.rename(document.url, at: position, newName: newName) else {
                    self.onStatusMessage?(L("Could not rename “{0}”", currentName))
                    NSSound.beep()
                    return
                }
                let fileCount = self.applyWorkspaceEdit(edit, in: workspace)
                self.onStatusMessage?(fileCount == 1 ? L("Renamed in 1 file") : L("Renamed in {0} files", fileCount))
                self.onRenameApplied?(fileCount)
            }
        }
    }

    private func applyWorkspaceEdit(_ edit: WorkspaceEdit, in workspace: Workspace) -> Int {
        var count = 0
        for (url, rawEdits) in edit.changes {
            let sorted = rawEdits.sorted { lhs, rhs in
                if lhs.range.start.line != rhs.range.start.line { return lhs.range.start.line > rhs.range.start.line }
                return lhs.range.start.character > rhs.range.start.character
            }
            if let doc = workspace.document(for: url) {
                if doc === self.document {
                    for textEdit in sorted {
                        let range = doc.range(of: textEdit.range)
                        if textView.shouldChangeText(in: range, replacementString: textEdit.newText) {
                            doc.storage.replaceCharacters(in: range, with: textEdit.newText)
                            textView.didChangeText()
                        }
                    }
                } else {
                    doc.storage.beginEditing()
                    for textEdit in sorted {
                        let range = doc.range(of: textEdit.range)
                        doc.storage.replaceCharacters(in: range, with: textEdit.newText)
                    }
                    doc.storage.endEditing()
                    workspace.textDidChange(doc)
                }
                count += 1
            } else if let text = try? String(contentsOf: url, encoding: .utf8) {
                let temp = Document(url: url, text: text)
                let mutable = NSMutableString(string: text)
                for textEdit in sorted {
                    let range = temp.range(of: textEdit.range)
                    if NSMaxRange(range) <= mutable.length {
                        mutable.replaceCharacters(in: range, with: textEdit.newText)
                    }
                }
                if (try? (mutable as String).write(to: url, atomically: true, encoding: .utf8)) != nil {
                    count += 1
                }
            }
        }
        refreshTabs()
        return count
    }

    func askClaudeAboutSelection() {
        guard let document else { return }
        var range = textView.selectedRange()
        if range.length == 0 {
            range = (textView.string as NSString).lineRange(for: range)
        }
        onAskAboutSelection?(document, range)
    }

    func fixDiagnostic(onLine line: Int) {
        guard let document, let (_, message) = diagnosticMessage(onLine: line) else { return }
        onFixDiagnostic?(document, line, message)
    }

    func inlineAI() {
        guard let document else { return }
        var range = textView.selectedRange()
        if range.length == 0 {
            // 選択が無ければ今の行
            range = (textView.string as NSString).lineRange(for: range)
        }
        onInlineAI?(document, range)
    }
}
