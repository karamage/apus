import AppKit
import ApusCore

/// Vim モードのオンオフ。全ウインドウで共通の設定として UserDefaults に置く
enum VimSetting {
    static let defaultsKey = "vimMode"
    static let changed = Notification.Name("ApusVimModeChanged")

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    static func toggle() { enabled.toggle() }
}

// Vim のキーをエンジンに渡し、返ってきた効果をテキストビューに適用する
extension EditorView {
    /// ステータスバーに出す文字列と、強調するかどうか
    var vimStatus: (text: String, active: Bool) {
        guard vimEnabled, document != nil else { return ("", false) }
        if let vimMessage { return (vimMessage, true) }
        let name: String
        switch vim.mode {
        case .normal: name = "NORMAL"
        case .insert: name = "INSERT"
        case .visual: name = "VISUAL"
        case .visualLine: name = "V-LINE"
        }
        let pending = vim.pendingDisplay
        return (pending.isEmpty ? name : name + "  " + pending, vim.mode != .normal || !pending.isEmpty)
    }

    @objc func vimSettingChanged() {
        vimEnabled = VimSetting.enabled
        vim.reset()
        vimMessage = nil
        if vimEnabled, let storage = textView.textStorage, textView.selectedRange().length == 0 {
            let caret = VimEngine.normalCaret(in: storage.mutableString, at: textView.selectedRange().location)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
        }
        updateVimAppearance()
    }

    /// ファイルを開き直したとき。ノーマルモードから始める
    func resetVim() {
        vim.reset()
        vimMessage = nil
        if vimEnabled, let storage = textView.textStorage, textView.selectedRange().length == 0 {
            let caret = VimEngine.normalCaret(in: storage.mutableString, at: textView.selectedRange().location)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
        }
        updateVimAppearance()
    }

    func updateVimAppearance() {
        let block = vimEnabled && document != nil && vim.mode != .insert
        if textView.vimBlockCursor != block {
            textView.vimBlockCursor = block
            // ノーマルモードでは細いカーソルを消して、文字の下にブロックを敷く
            textView.insertionPointColor = block ? .clear : Theme.dawn
            textView.needsDisplay = true
        }
        onVimStatusChanged?(vimStatus.text, vimStatus.active)
    }

    /// CodeTextView の keyDown から呼ぶ。処理したら true
    func handleVimKey(_ event: NSEvent) -> Bool {
        guard vimEnabled, document != nil, !textView.hasMarkedText() else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        if flags.contains(.command) { return false }
        let control = flags.contains(.control)
        let bare = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if vim.mode == .insert {
            guard event.keyCode == 53 || (control && (bare == "[" || bare == "c")) else { return false }
            completion.hide()
            runVim(.escape)
            return true
        }
        completion.hide()
        let inCommandLine = vim.commandLine != nil
        switch event.keyCode {
        case 53: runVim(.escape)
        case 36, 76: runVim(.enter)
        case 51: runVim(.backspace)
        case 123 where !inCommandLine: runVim(.char("h"))
        case 124 where !inCommandLine: runVim(.char("l"))
        case 125 where !inCommandLine: runVim(.char("j"))
        case 126 where !inCommandLine: runVim(.char("k"))
        case 117 where !inCommandLine: runVim(.char("x"))  // forward delete
        default:
            if control {
                if let c = bare.first { runVim(c == "[" ? .escape : .ctrl(c)) }
            } else if let characters = event.characters {
                // 日本語入力がオンでも、キーそのものの文字が届く
                for c in characters where !c.unicodeScalars.contains(where: { $0.value >= 0xF700 && $0.value <= 0xF8FF }) {
                    runVim(.char(c))
                }
            }
        }
        // ノーマルモードの打鍵は文字として入れない
        return true
    }

    /// マウスで選択し終えたとき。範囲があればビジュアルモード、なければカーソルを改行の上から外す
    func vimMouseSelection() {
        guard vimEnabled, document != nil, let storage = textView.textStorage else { return }
        if let range = vim.userSelected(textView.selectedRange(), text: storage.mutableString) {
            textView.setSelectedRange(range)
        }
        vimMessage = nil
        updateVimAppearance()
    }

    private func runVim(_ key: VimKey) {
        guard let document, let storage = textView.textStorage else { return }
        vimMessage = nil
        loadRegisterFromPasteboard()
        let lineHeight = max(1, textView.rectForLine(containing: textView.selectedRange().location).height)
        vim.pageLines = max(2, Int(scrollView.contentView.bounds.height / lineHeight))
        let effects = vim.handle(key, text: storage.mutableString, selection: textView.selectedRange())

        textView.breakUndoCoalescing()
        var undid = false
        var scroll: VimScroll?
        for effect in effects {
            switch effect {
            case .replace(let range, let string):
                guard NSMaxRange(range) <= storage.length else { continue }
                if textView.shouldChangeText(in: range, replacementString: string) {
                    storage.replaceCharacters(in: range, with: NSAttributedString(string: string, attributes: Document.baseAttributes))
                    textView.didChangeText()
                }
            case .select(let range, let head):
                // 取り消しの後はエンジンの知っている位置が古い
                guard !undid, NSMaxRange(range) <= storage.length else { continue }
                textView.setSelectedRange(range)
                textView.scrollRangeToVisible(NSRange(location: min(head, storage.length), length: 0))
            case .undo(let count):
                for _ in 0..<count where document.undoManager.canUndo { document.undoManager.undo() }
                undid = true
            case .redo(let count):
                for _ in 0..<count where document.undoManager.canRedo { document.undoManager.redo() }
                undid = true
            case .yank(let text, _):
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
                knownPasteboardChange = pasteboard.changeCount
            case .save:
                saveForVim(document)
            case .close(let force):
                if !force, document.isDirty {
                    vimMessage = L("No write since last change (add ! to override)")
                    NSSound.beep()
                } else {
                    close(document, discard: force)
                    resetVim()
                    return
                }
            case .saveAndClose:
                if saveForVim(document) {
                    close(document)
                    resetVim()
                    return
                }
            case .scroll(let position):
                scroll = position
            case .beep:
                NSSound.beep()
            case .message(let text):
                vimMessage = text
            }
        }
        if undid {
            let caret = VimEngine.normalCaret(in: storage.mutableString, at: textView.selectedRange().location)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            textView.scrollRangeToVisible(NSRange(location: caret, length: 0))
        }
        if let scroll { scrollCaret(scroll) }
        updateVimAppearance()
    }

    @discardableResult
    private func saveForVim(_ document: Document) -> Bool {
        do {
            try workspace?.save(document)
            refreshTabs()
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    /// ヤンクはシステムのクリップボードと共有する（clipboard=unnamed と同じ）。外でコピーしたものは p で貼れる
    private func loadRegisterFromPasteboard() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != knownPasteboardChange else { return }
        knownPasteboardChange = pasteboard.changeCount
        if let text = pasteboard.string(forType: .string) {
            vim.register = VimRegister(text: text, linewise: text.hasSuffix("\n"))
        }
    }

    private func scrollCaret(_ position: VimScroll) {
        let rect = textView.rectForLine(containing: textView.selectedRange().location)
        let visible = scrollView.contentView.bounds
        var y: CGFloat
        switch position {
        case .center: y = rect.midY - visible.height / 2
        case .top: y = rect.minY
        case .bottom: y = rect.maxY - visible.height
        }
        y = max(0, min(y, textView.bounds.height - visible.height))
        scrollView.contentView.scroll(to: NSPoint(x: visible.minX, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}
