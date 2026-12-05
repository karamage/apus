import AppKit
import ApusCore

// Snapshot (self-check)
extension MainWindowController {
    /// APUS_SNAPSHOT で起動したとき、画面を PNG に書き出して終了する。見た目の確認と README の画像に使う
    func runSnapshotScenario(_ env: [String: String]) {
        if let size = env["APUS_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
            window?.setContentSize(NSSize(width: size[0], height: size[1]))
        }
        if let folder = env["APUS_OPEN"] {
            openWorkspace(URL(fileURLWithPath: folder))
            for file in (env["APUS_FILES"] ?? "").split(separator: ",") {
                open(URL(fileURLWithPath: folder).appendingPathComponent(String(file)))
            }
            if let line = env["APUS_LINE"].flatMap(Int.init) { editor.reveal(line: line - 1) }
        }
        let scene = env["APUS_SCENE"] ?? ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            switch scene {
            case "palette": self.presentPalette(.files)
            case "commands": self.presentPalette(.commands)
            case "symbols": self.presentPalette(.symbols)
            case "search": self.presentSearch(initialQuery: "Theme")
            case "problems":
                if let document = self.editor.document {
                    document.diagnostics = [
                        Diagnostic(
                            range: LSPRange(start: LSPPosition(line: 10, character: 4), end: LSPPosition(line: 10, character: 18)),
                            severity: .error,
                            message: "Cannot find 'unknownValue' in scope",
                            source: "sourcekit"),
                        Diagnostic(
                            range: LSPRange(start: LSPPosition(line: 22, character: 8), end: LSPPosition(line: 22, character: 20)),
                            severity: .warning,
                            message: "Variable 'result' was never mutated; consider changing to 'let' constant",
                            source: "sourcekit"),
                    ]
                    self.editor.textView.needsDisplay = true
                    self.editor.gutter.needsDisplay = true
                }
                self.showProblems(nil)
            case "agent": self.playAgentDemo()
            case "review": self.playAgentDemo(); self.reviewChanges(nil)
            case "inline":
                if let document = self.editor.document {
                    let range = (document.storage.string as NSString).lineRange(for: NSRange(location: document.lineStarts[min(document.lineStarts.count - 1, 14)], length: 1))
                    self.showInlinePrompt(document, range)
                    self.inlinePrompt?.field.stringValue = "Make this async and throw instead of returning nil"
                }
            case "inline-diff":
                if let document = self.editor.document {
                    let startIdx = min(document.lineStarts.count - 1, 10)
                    let endIdx = min(document.lineStarts.count - 1, 14)
                    let start = document.lineStarts[startIdx]
                    let end = document.lineStarts[endIdx]
                    let range = NSRange(location: start, length: max(1, end - start))
                    self.showInlinePrompt(document, range)
                    self.inlinePrompt?.field.stringValue = "Add async throws and explicit logging"
                    let original = (document.storage.string as NSString).substring(with: range)
                    let proposed = "// Refactored for Swift concurrency\n" + original.replacingOccurrences(of: "func ", with: "func ") + "    debugLog(\"completed\")\n"
                    self.pendingInlineReplacement = (document: document, range: range, original: original, code: proposed)
                    self.inlinePrompt?.showPreview(old: original, new: proposed)
                }
            case "build", "run", "test":
                // Xcode プロジェクトはスキームが分かってから動かす
                let action = BuildAction(rawValue: scene) ?? .build
                self.whenSchemeReady(attempts: 240) { self.runAction(action) }
            case "live":
                // 本物の claude に頼む。端から端までの動作確認用
                if let model = env["APUS_MODEL"] { UserDefaults.standard.set(model, forKey: "claudeModel") }
                self.showAgent(true)
                self.agentPanel.prefill(env["APUS_PROMPT"] ?? "Explain this project in two sentences.", send: true)
            case "complete":
                self.typeWhenLanguageServerReady(env, attempts: 40)
            case "git":
                // git の状態は裏で読むので、読み終わるのを少し待つ
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.presentSourceControl(selecting: nil) }
            case "working":
                self.horizon.set(.working(Theme.dawn))
            case "vim":
                self.playVimKeys(env["APUS_VIM_KEYS"] ?? "jjwwdwviw")
            default: break
            }
        }
        let delay = Double(env["APUS_DELAY"] ?? "") ?? 3.0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.capture(to: env["APUS_SNAPSHOT"]!)
            NSApp.terminate(nil)
        }
    }

    /// Vim モードを（設定には残さずに）有効にし、本物のキーイベントを keyDown に流す
    func playVimKeys(_ keys: String) {
        editor.vimEnabled = true
        editor.resetVim()
        window?.makeFirstResponder(editor.textView)
        for ch in keys {
            let text = String(ch)
            let code: UInt16 = ch == "\u{1B}" ? 53 : 0
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
            else { continue }
            editor.textView.keyDown(with: event)
        }
    }

    /// 実際の打鍵と同じ経路（insertText / insertNewline）で入力し、補完が出るところまで見る
    func typeWhenLanguageServerReady(_ env: [String: String], attempts: Int) {
        guard let document = editor.document else { return }
        if workspace?.lspState != .ready, attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.typeWhenLanguageServerReady(env, attempts: attempts - 1)
            }
            return
        }
        let tv = editor.textView
        let line = Int(env["APUS_TYPE_LINE"] ?? "37") ?? 37
        let end = document.lineStarts[min(line, document.lineStarts.count - 1)] - 1
        tv.setSelectedRange(NSRange(location: end, length: 0))
        tv.insertNewline(nil)
        for ch in (env["APUS_TYPE"] ?? "if done {") { tv.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        if env["APUS_TYPE_NEWLINE"] == "1" { tv.insertNewline(nil) }
        for ch in (env["APUS_TYPE2"] ?? "") { tv.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    func whenSchemeReady(attempts: Int, _ body: @escaping () -> Void) {
        guard let workspace else { return }
        let isXcode: Bool
        switch workspace.kind {
        case .xcodeProject, .xcodeWorkspace: isXcode = true
        default: isXcode = false
        }
        if isXcode, workspace.scheme == nil, attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.whenSchemeReady(attempts: attempts - 1, body) }
            return
        }
        body()
    }

    func playAgentDemo() {
        guard let workspace else { return }
        showAgent(true)
        let file = editor.document?.url.path ?? workspace.root.appendingPathComponent("Sources/main.swift").path
        let name = (file as NSString).lastPathComponent
        let events: [ClaudeEvent] = [
            .started(sessionID: "demo", model: nil),
            .toolUse(id: "1", name: "Read", summary: "Read \(name)", filePath: file),
            .toolResult(id: "1", isError: false, preview: ""),
            .toolUse(id: "2", name: "Grep", summary: "Search “TaskStore”", filePath: nil),
            .toolResult(id: "2", isError: false, preview: ""),
            .textComplete("The store reloads every row on each change, which is why the list stutters. I made `TaskStore` publish a diff instead:\n\n- `apply(_:)` now returns the inserted and removed indices\n- the list animates only those rows\n\n```swift\nfunc apply(_ change: Change) -> RowDiff {\n    let before = tasks\n    tasks = change.applied(to: tasks)\n    return RowDiff(from: before, to: tasks)\n}\n```"),
            .toolUse(id: "3", name: "Edit", summary: "Edit \(name)", filePath: file),
            .toolResult(id: "3", isError: false, preview: ""),
            .toolUse(id: "4", name: "Bash", summary: "$ swift build", filePath: nil),
            .toolResult(id: "4", isError: false, preview: ""),
            .textComplete("Build passes. Review the diff to keep or revert it."),
            .finished(ClaudeResult(isError: false, text: "", sessionID: "demo", durationMs: 18_400, costUSD: 0.042, turns: 3)),
        ]
        agentPanel.playDemo(events: events, prompt: "The task list stutters when I add an item. Can you fix it?")
        // 変更の確認画面を見せるため、開いているファイルの「変更前」を作る
        if let document = editor.document {
            let after = document.storage.string
            var lines = after.components(separatedBy: "\n")
            if lines.count > 12 {
                lines.remove(at: 10)
                lines.insert("    // TODO: reload everything", at: 8)
            }
            let change = ProjectSnapshot.Change(path: workspace.relativePath(document.url), kind: .modified, before: lines.joined(separator: "\n"), after: after)
            agent?.injectDemoChanges([change])
            agentPanel.setChanges([change])
        }
    }

    func capture(to path: String) {
        guard let view = window?.contentView else { return }
        view.layoutSubtreeIfNeeded()
        let scale = window?.backingScaleFactor ?? 2
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return }
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let cg = context.cgContext
        // 層の木をそのまま描く。cacheDisplay では CALayer で描いた部分（地平線など）が抜ける
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)
        view.layer?.render(in: cg)
        // 補完候補のような子ウィンドウも、同じ位置に重ねて描く
        if let window {
            for child in window.childWindows ?? [] where child.isVisible {
                guard let childView = child.contentView, let layer = childView.layer else { continue }
                let origin = window.convertPoint(fromScreen: child.frame.origin)
                cg.saveGState()
                cg.translateBy(x: origin.x, y: size.height - origin.y - child.frame.height)
                layer.render(in: cg)
                cg.restoreGState()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
