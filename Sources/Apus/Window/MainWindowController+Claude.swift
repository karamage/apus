import AppKit
import ApusCore

// Claude
extension MainWindowController {
    func agentContext() -> (String?, String) {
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

    func showInlinePrompt(_ document: Document, _ range: NSRange) {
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

    func closeInlinePrompt() {
        inlineRun?.cancel()
        inlineRun = nil
        inlinePrompt?.removeFromSuperview()
        inlinePrompt = nil
        editor.mark(nil)
        updateHorizon()
        window?.makeFirstResponder(editor.textView)
    }

    func runInline(_ instruction: String, document: Document, range: NSRange) {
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
                    self?.statusBar.activity = message == ClaudeRun.stoppedMessage ? "" : "Claude: \(message.prefix(120))"
                }
            })
    }

    func applyInline(_ answer: String, original: String, document: Document, range: NSRange, failed: Bool) {
        defer { closeInlinePrompt() }
        editor.mark(nil)
        guard !failed else {
            statusBar.activity = L("Claude could not rewrite the selection.")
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
                statusBar.activity = L("The code changed while Claude was working; nothing was replaced.")
                return
            }
        }
        if editor.document !== document { editor.show(document) }
        editor.textView.insertText(code, replacementRange: target)
        let inserted = NSRange(location: target.location, length: (code as NSString).length)
        editor.textView.setSelectedRange(inserted)
        editor.flash(inserted)
    }
}
