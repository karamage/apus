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
        return (context, label)
    }

    /// Composer に添付された `@` コンテキスト（ファイル・選択範囲・エラー・Git 差分・開いているタブ）を Claude 向けテキストへまとめる
    func buildAttachmentContext(_ attachments: [ContextAttachment]) -> String? {
        guard let workspace else { return nil }
        var sections: [String] = []
        for attachment in attachments {
            switch attachment {
            case .selection(let path, let first, let last, let text):
                sections.append("Attached selection from \(path) (lines \(first)–\(last)):\n```swift\n\(text)\n```")
            case .file(let path):
                let url = workspace.root.appendingPathComponent(path)
                let content = workspace.document(for: url)?.storage.string ?? (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                if !content.isEmpty {
                    let snippet = content.count > 12_000 ? String(content.prefix(12_000)) + "\n// ... (truncated)" : content
                    sections.append("Attached file \(path):\n```swift\n\(snippet)\n```")
                } else {
                    sections.append("Attached file reference: \(path)")
                }
            case .errors:
                let problems = console.problems.prefix(30)
                if problems.isEmpty {
                    sections.append("Current diagnostics/build errors: none.")
                } else {
                    let list = problems.map { "- [\($0.severity == .error ? "error" : "warning")] \($0.displayPath):\($0.line + 1):\($0.column + 1): \($0.message)" }.joined(separator: "\n")
                    sections.append("Current diagnostics and build errors:\n\(list)")
                }
            case .gitDiff:
                if let repo = workspace.repository {
                    let files = workspace.git.files
                    if files.isEmpty {
                        sections.append("Git status: working tree is clean.")
                    } else {
                        let summary = files.prefix(20).map { "- \($0.change.rawValue) \($0.path)" }.joined(separator: "\n")
                        var extra = "Git changed files (branch \(workspace.git.branch ?? "HEAD")):\n\(summary)"
                        if let first = files.first {
                            let diff = repo.diffTexts(for: first, staged: false)
                            let lines = LineDiff.folded(LineDiff.diff(old: diff.old, new: diff.new), context: 2)
                                .prefix(80)
                                .map { line -> String in
                                    switch line.kind {
                                    case .added: return "+" + line.text
                                    case .removed: return "-" + line.text
                                    case .same: return " " + line.text
                                    case .fold: return "..."
                                    }
                                }.joined(separator: "\n")
                            if !lines.isEmpty {
                                extra += "\nSample diff (\(first.path)):\n```diff\n\(lines)\n```"
                            }
                        }
                        sections.append(extra)
                    }
                }
            case .openTabs:
                let list = editor.tabs.map { workspace.relativePath($0.url) }
                if !list.isEmpty {
                    sections.append("Open editor tabs:\n" + list.map { "- \($0)" }.joined(separator: "\n"))
                }
            }
        }
        return sections.isEmpty ? nil : sections.joined(separator: "\n\n")
    }

    func attachFileToClaude(_ url: URL) {
        guard let workspace else { return }
        let relative = workspace.relativePath(url)
        showAgent(true)
        agentPanel.attach(.file(relative))
    }

    func askClaudeAboutSelection(_ document: Document, _ range: NSRange) {
        guard let workspace else { return }
        let relative = workspace.relativePath(document.url)
        let first = document.line(at: range.location) + 1
        let last = document.line(at: max(range.location, NSMaxRange(range) - 1)) + 1
        let ns = document.storage.string as NSString
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: ns.length))
        let text = clamped.length < 8000 ? ns.substring(with: clamped) : String(ns.substring(with: clamped).prefix(8000))
        showAgent(true)
        agentPanel.attach(.selection(path: relative, firstLine: first, lastLine: last, text: text))
    }

    func fixSingleDiagnostic(document: Document, line: Int, message: String) {
        guard let workspace else { return }
        let relative = workspace.relativePath(document.url)
        showAgent(true)
        agentPanel.prefill(
            L("Fix this Swift error in {0}:{1} and verify with a build:\n{2}", relative, line + 1, message),
            send: true, mode: .edit)
    }

    func fixProblemsWithClaude(_ problems: [ConsoleView.ProblemItem]) {
        let errors = problems.filter { $0.severity == .error }.prefix(20)
        guard !errors.isEmpty else { return }
        let list = errors.map { "- \($0.displayPath):\($0.line + 1):\($0.column + 1): \($0.message)" }.joined(separator: "\n")
        showAgent(true)
        agentPanel.prefill(
            L("The build failed with these errors. Fix them, then run the build again to confirm.\n\n{0}", list),
            send: true, mode: .edit)
    }

    func askClaudeAboutSearch(query: String, matches: [SearchMatch]) {
        let preview = matches.prefix(25).map { "- \($0.path):\($0.line + 1): \($0.preview)" }.joined(separator: "\n")
        showAgent(true)
        agentPanel.prefill(
            L("Regarding “{0}” in these locations:\n{1}\n\n", query, preview),
            send: false)
    }

    func insertCodeFromAgent(_ code: String) {
        guard editor.document != nil else {
            NSSound.beep()
            return
        }
        let range = editor.textView.selectedRange()
        editor.textView.insertText(code, replacementRange: range)
        let inserted = NSRange(location: range.location, length: (code as NSString).length)
        editor.textView.setSelectedRange(inserted)
        editor.flash(inserted)
        window?.makeFirstResponder(editor.textView)
    }

    // MARK: Inline Prompt (⌘K) with Live Diff Preview

    func showInlinePrompt(_ document: Document, _ range: NSRange) {
        inlinePrompt?.removeFromSuperview()
        pendingInlineReplacement = nil
        let ns = document.storage.string as NSString
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: ns.length))
        let original = ns.substring(with: clamped)
        let isGenerating = original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let prompt = InlinePrompt(isGenerating: isGenerating)
        let width = min(680, max(360, editor.bounds.width - 72))
        positionInlinePrompt(prompt, range: clamped, width: width, height: 42)
        editor.addSubview(prompt)
        editor.mark(clamped)
        editor.textView.setSelectedRange(NSRange(location: clamped.location, length: 0))
        window?.makeFirstResponder(prompt.field)
        inlinePrompt = prompt

        prompt.onResize = { [weak self, weak prompt] height in
            guard let self, let prompt else { return }
            self.positionInlinePrompt(prompt, range: clamped, width: width, height: height)
        }
        prompt.onCancel = { [weak self] in self?.closeInlinePrompt() }
        prompt.onAccept = { [weak self] in self?.acceptInlinePreview() }
        prompt.onSubmit = { [weak self] instruction in
            self?.runInline(instruction, document: document, range: clamped, isGenerating: isGenerating)
        }
    }

    private func positionInlinePrompt(_ prompt: InlinePrompt, range: NSRange, width: CGFloat, height: CGFloat) {
        let lineRect = editor.textView.rectForLine(containing: range.location)
        let origin = editor.textView.convert(NSPoint(x: 0, y: lineRect.minY), to: editor)
        var y = origin.y - height - 8
        if y < 40 {
            let lastRect = editor.textView.rectForLine(containing: max(range.location, NSMaxRange(range) - 1))
            y = editor.textView.convert(NSPoint(x: 0, y: lastRect.maxY), to: editor).y + 8
        }
        if y + height > editor.bounds.height - 12 {
            y = max(40, editor.bounds.height - height - 12)
        }
        prompt.frame = NSRect(x: editor.gutter.frame.maxX + 20, y: y, width: width, height: height)
    }

    func closeInlinePrompt() {
        inlineRun?.cancel()
        inlineRun = nil
        pendingInlineReplacement = nil
        inlinePrompt?.removeFromSuperview()
        inlinePrompt = nil
        editor.mark(nil)
        updateHorizon()
        window?.makeFirstResponder(editor.textView)
    }

    func runInline(_ instruction: String, document: Document, range: NSRange, isGenerating: Bool) {
        guard let workspace else { return }
        guard ClaudeRun.isAvailable else {
            NSSound.beep()
            return
        }
        inlineRun?.cancel()
        let ns = document.storage.string as NSString
        let original = ns.substring(with: range)
        let firstLine = document.line(at: range.location)
        let contextStart = document.lineStarts[max(0, firstLine - 40)]
        let lastLine = document.line(at: NSMaxRange(range))
        let contextEndLine = min(document.lineStarts.count - 1, lastLine + 40)
        let contextEnd = contextEndLine + 1 < document.lineStarts.count ? document.lineStarts[contextEndLine + 1] : ns.length
        let surrounding = ns.substring(with: NSRange(location: contextStart, length: contextEnd - contextStart))
        let prompt: String
        if isGenerating {
            prompt = """
                Write Swift code to insert at line \(firstLine + 1) of \(workspace.relativePath(document.url)) according to the instruction.
                Reply with only the Swift code inside one ```swift block. No explanation. Match the surrounding indentation.

                Instruction: \(instruction)

                Surrounding code, for reference only:
                ```swift
                \(surrounding)
                ```
                """
        } else {
            prompt = """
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
        }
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
                        self?.presentInlinePreview(answer, original: original, document: document, range: range, failed: result.isError)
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

    func presentInlinePreview(_ answer: String, original: String, document: Document, range: NSRange, failed: Bool) {
        inlineRun = nil
        updateHorizon()
        guard !failed else {
            closeInlinePrompt()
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
        pendingInlineReplacement = (document: document, range: range, original: original, code: code)
        inlinePrompt?.showPreview(old: original, new: code)
    }

    func acceptInlinePreview() {
        guard let pending = pendingInlineReplacement else {
            closeInlinePrompt()
            return
        }
        defer { closeInlinePrompt() }
        let document = pending.document
        let original = pending.original
        let code = pending.code
        let ns = document.storage.string as NSString
        var target = pending.range
        if NSMaxRange(target) > ns.length || ns.substring(with: target) != original {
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
