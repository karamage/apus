import AppKit
import ApusCore

/// コードを書く面。TextKit 1 を明示して使う（行番号やエラー表示の位置計算が安定していて、軽い）
final class CodeTextView: NSTextView {
    weak var editor: EditorView?
    var currentLineColor = Theme.currentLine
    /// Vim のノーマルモードとビジュアルモード。カーソルを文字幅のブロックで描く
    var vimBlockCursor = false

    private var hoverTimer: DispatchWorkItem?
    private var lastHoverPoint: NSPoint = .zero
    private var hoverTrackingArea: NSTrackingArea?
    private var matchedBrackets: (open: Int, close: Int)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager, let textContainer, let document = editor?.document else { return }
        // 今いる行
        if selectedRange().length == 0 {
            let lineRect = rectForLine(containing: selectedRange().location)
            currentLineColor.setFill()
            NSRect(x: 0, y: lineRect.minY, width: bounds.width, height: lineRect.height).fill()
            if vimBlockCursor { drawBlockCursor(in: lineRect) }
        }
        // 対応する括弧のハイライト
        if let brackets = matchedBrackets {
            drawBracketHighlight(at: brackets.open)
            drawBracketHighlight(at: brackets.close)
        }
        // 波線と、行末に置く診断メッセージ
        let visibleGlyphs = layoutManager.glyphRange(forBoundingRect: rect, in: textContainer)
        let visibleChars = layoutManager.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
        var messagesByLine: [Int: (DiagnosticSeverity, String)] = [:]
        for diagnostic in document.diagnostics {
            let range = document.range(of: diagnostic.range)
            let line = document.line(at: range.location)
            if let existing = messagesByLine[line], existing.0 <= diagnostic.severity { continue }
            messagesByLine[line] = (diagnostic.severity, diagnostic.message)
            guard NSIntersectionRange(range, visibleChars).length > 0 || NSLocationInRange(range.location, visibleChars)
            else { continue }
            drawSquiggle(range.length == 0 ? NSRange(location: range.location, length: 1) : range, Theme.severityColor(diagnostic.severity))
        }
        for issue in document.buildIssues where issue.line - 1 < document.lineStarts.count {
            let line = issue.line - 1
            if messagesByLine[line] == nil { messagesByLine[line] = (issue.severity, issue.message) }
        }
        pendingMessages = messagesByLine
        let firstLine = document.line(at: visibleChars.location)
        let lastLine = document.line(at: NSMaxRange(visibleChars))
        visibleLines = firstLine...max(firstLine, lastLine)
    }

    private var pendingMessages: [Int: (DiagnosticSeverity, String)] = [:]
    private var visibleLines: ClosedRange<Int> = 0...0

    /// 診断メッセージは文字の上に描く。行が長いときは札がコードに重なるため
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for (line, entry) in pendingMessages where visibleLines.contains(line) {
            drawInlineMessage(line: line, severity: entry.0, message: entry.1)
        }
    }

    private func drawBracketHighlight(at location: Int) {
        guard let layoutManager, let textContainer, let storage = textStorage, location >= 0, location < storage.length else { return }
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: location, length: 1), actualCharacterRange: nil)
        let r = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        guard !r.isEmpty else { return }
        let box = r.insetBy(dx: -1, dy: 0.5)
        let path = NSBezierPath(roundedRect: box, xRadius: 2.5, yRadius: 2.5)
        Theme.dawn.withAlphaComponent(0.14).setFill()
        path.fill()
        Theme.dawn.withAlphaComponent(0.45).setStroke()
        path.lineWidth = 0.8
        path.stroke()
    }

    private func refreshMatchedBrackets() {
        let old = matchedBrackets
        if selectedRange().length == 0 {
            matchedBrackets = BracketMatcher.findMatch(in: string, at: selectedRange().location)
        } else {
            matchedBrackets = nil
        }
        if old?.open != matchedBrackets?.open || old?.close != matchedBrackets?.close {
            if let old {
                setNeedsDisplay(rectForLine(containing: old.open))
                setNeedsDisplay(rectForLine(containing: old.close))
            }
            if let matchedBrackets {
                setNeedsDisplay(rectForLine(containing: matchedBrackets.open))
                setNeedsDisplay(rectForLine(containing: matchedBrackets.close))
            }
        }
    }

    /// 行のベースラインの y。行番号をコードの文字と同じ高さに置くのに使う
    func baselineForLine(containing location: Int) -> CGFloat {
        guard let layoutManager, let storage = textStorage, storage.length > 0, location < storage.length else {
            let rect = rectForLine(containing: location)
            return rect.minY + (rect.height + Theme.code.ascender - Theme.code.descender) / 2 - 2
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: location)
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return fragment.minY + layoutManager.location(forGlyphAt: glyph).y + textContainerOrigin.y
    }

    func rectForLine(containing location: Int) -> NSRect {
        guard let layoutManager else { return .zero }
        let length = textStorage?.length ?? 0
        if length == 0 {
            let height = layoutManager.defaultLineHeight(for: Theme.code) * 1.18
            return NSRect(x: 0, y: textContainerOrigin.y, width: bounds.width, height: height)
        }
        if location >= length, layoutManager.extraLineFragmentTextContainer != nil {
            return layoutManager.extraLineFragmentRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: min(location, max(0, length - 1)))
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    /// 文字の下に敷くので、カーソルの上の文字も読める。点滅はさせない
    private func drawBlockCursor(in lineRect: NSRect) {
        guard let layoutManager, let textContainer else { return }
        let ns = string as NSString
        let location = selectedRange().location
        var x = lineRect.minX + textContainer.lineFragmentPadding
        var width = ("m" as NSString).size(withAttributes: [.font: Theme.code]).width
        if location < ns.length {
            let glyph = layoutManager.glyphIndexForCharacter(at: location)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            x = fragment.minX + layoutManager.location(forGlyphAt: glyph).x + textContainerOrigin.x
            if ns.character(at: location) != 0x0A {
                let glyphs = layoutManager.glyphRange(
                    forCharacterRange: ns.rangeOfComposedCharacterSequence(at: location), actualCharacterRange: nil)
                width = max(2, layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer).width)
            }
        }
        Theme.dawn.withAlphaComponent(0.4).setFill()
        NSRect(x: x, y: lineRect.minY + 1, width: width, height: lineRect.height - 2).fill(using: .sourceOver)
    }

    private func drawSquiggle(_ range: NSRange, _ color: NSColor) {
        guard let layoutManager, let textContainer else { return }
        let length = textStorage?.length ?? 0
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: length))
        guard clamped.length > 0 else { return }
        let glyphs = layoutManager.glyphRange(forCharacterRange: clamped, actualCharacterRange: nil)
        layoutManager.enumerateEnclosingRects(
            forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: textContainer
        ) { rect, _ in
            let r = rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)
            let path = NSBezierPath()
            let y = r.maxY - 2
            var x = r.minX
            path.move(to: NSPoint(x: x, y: y))
            var up = true
            while x < r.maxX {
                x += 2
                path.line(to: NSPoint(x: x, y: up ? y - 1.5 : y))
                up.toggle()
            }
            color.withAlphaComponent(0.9).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }

    private func drawInlineMessage(line: Int, severity: DiagnosticSeverity, message: String) {
        guard let document = editor?.document, let layoutManager else { return }
        let start = document.lineStarts[line]
        let end = line + 1 < document.lineStarts.count ? document.lineStarts[line + 1] - 1 : document.storage.length
        let lineRect = rectForLine(containing: start)
        var x = textContainerOrigin.x + 24
        if end > start {
            let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: start, length: end - start), actualCharacterRange: nil)
            let used = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer!)
            x = used.maxX + textContainerOrigin.x + 28
        }
        let color = Theme.severityColor(severity)
        let firstLine = message.split(separator: "\n").first.map(String.init) ?? message
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Theme.ui(max(10, Theme.codeSize - 1.5)), .foregroundColor: color.withAlphaComponent(0.85),
        ]
        let text = firstLine as NSString
        let size = text.size(withAttributes: attrs)
        var available = visibleRect.maxX - x - 16
        var opaque = false
        if available < min(size.width, 220) {
            // 行が長くて行末に置けないときは、見えている範囲の右端にコードの上から重ねる
            let width = min(size.width, max(160, visibleRect.width * 0.45))
            x = visibleRect.maxX - width - 24
            available = width
            opaque = true
        }
        let width = min(size.width, available)
        let pill = NSRect(x: x - 8, y: lineRect.minY + 1, width: width + 16, height: lineRect.height - 2)
        if opaque {
            Theme.raised.setFill()
            NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
        }
        color.withAlphaComponent(opaque ? 0.16 : 0.08).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
        text.draw(
            with: NSRect(x: x, y: lineRect.minY + (lineRect.height - size.height) / 2, width: width, height: size.height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }

    // MARK: Editing behavior

    override func insertNewline(_ sender: Any?) {
        editor?.clearPlaceholders()
        let ns = string as NSString
        let caret = selectedRange().location
        let lineRange = ns.lineRange(for: NSRange(location: caret, length: 0))
        let beforeCaret = ns.substring(with: NSRange(location: lineRange.location, length: caret - lineRange.location))
        let indent = String(beforeCaret.prefix { $0 == " " || $0 == "\t" })
        let trimmed = beforeCaret.trimmingCharacters(in: .whitespaces)
        let opensBlock = trimmed.hasSuffix("{") || trimmed.hasSuffix("(") || trimmed.hasSuffix("[")
        let next = caret < ns.length ? ns.character(at: caret) : 0
        let closesNext = next == 0x7D || next == 0x29 || next == 0x5D
        if opensBlock && closesNext {
            // { | } で改行したら、閉じ括弧を次の行に送って間に入る
            let inner = "\n" + indent + "    "
            insertText(inner + "\n" + indent, replacementRange: selectedRange())
            setSelectedRange(NSRange(location: caret + (inner as NSString).length, length: 0))
        } else {
            insertText("\n" + indent + (opensBlock ? "    " : ""), replacementRange: selectedRange())
        }
    }

    override func insertTab(_ sender: Any?) {
        if editor?.completion.isVisible == true {
            editor?.completion.accept()
            return
        }
        if editor?.advancePlaceholder() == true {
            return
        }
        if selectedRange().length > 0 {
            shiftSelection(by: 1)
            return
        }
        let ns = string as NSString
        let caret = selectedRange().location
        let lineStart = ns.lineRange(for: NSRange(location: caret, length: 0)).location
        let column = caret - lineStart
        insertText(String(repeating: " ", count: 4 - column % 4), replacementRange: selectedRange())
    }

    override func insertBacktab(_ sender: Any?) { shiftSelection(by: -1) }

    func shiftSelection(by direction: Int) {
        let ns = string as NSString
        let lines = ns.lineRange(for: selectedRange())
        let text = ns.substring(with: lines)
        var result: [String] = []
        for line in text.components(separatedBy: "\n") {
            if direction > 0 {
                result.append(line.isEmpty ? line : "    " + line)
            } else {
                var removed = 0
                var out = Substring(line)
                while removed < 4, out.first == " " { out = out.dropFirst(); removed += 1 }
                result.append(String(out))
            }
        }
        let replacement = result.joined(separator: "\n")
        if shouldChangeText(in: lines, replacementString: replacement) {
            textStorage?.replaceCharacters(in: lines, with: replacement)
            didChangeText()
            setSelectedRange(NSRange(location: lines.location, length: (replacement as NSString).length))
        }
    }

    func toggleComment() {
        let ns = string as NSString
        let lines = ns.lineRange(for: selectedRange())
        var text = ns.substring(with: lines)
        let trailingNewline = text.hasSuffix("\n")
        if trailingNewline { text.removeLast() }
        let rows = text.components(separatedBy: "\n")
        let allCommented = rows.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        let minIndent = rows.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.prefix { $0 == " " }.count }.min() ?? 0
        let updated = rows.map { row -> String in
            if row.trimmingCharacters(in: .whitespaces).isEmpty { return row }
            if allCommented {
                guard let range = row.range(of: "//") else { return row }
                var copy = row
                copy.removeSubrange(range)
                if copy[range.lowerBound...].hasPrefix(" ") { copy.remove(at: range.lowerBound) }
                return copy
            }
            let index = row.index(row.startIndex, offsetBy: minIndent)
            return String(row[..<index]) + "// " + String(row[index...])
        }
        let replacement = updated.joined(separator: "\n") + (trailingNewline ? "\n" : "")
        if shouldChangeText(in: lines, replacementString: replacement) {
            textStorage?.replaceCharacters(in: lines, with: replacement)
            didChangeText()
            setSelectedRange(NSRange(location: lines.location, length: (replacement as NSString).length))
        }
    }

    /// 選択行を 1 行上または下に移動する（⌥↑ / ⌥↓）
    func moveLines(direction: Int) {
        let ns = string as NSString
        let sel = selectedRange()
        let linesRange = ns.lineRange(for: sel)
        if direction < 0 {
            guard linesRange.location > 0 else { return }
            let prevLine = ns.lineRange(for: NSRange(location: linesRange.location - 1, length: 0))
            let combined = NSRange(location: prevLine.location, length: prevLine.length + linesRange.length)
            var moving = ns.substring(with: linesRange)
            var swapped = ns.substring(with: prevLine)
            if !moving.hasSuffix("\n") {
                moving += "\n"
                if swapped.hasSuffix("\n") { swapped.removeLast() }
            }
            let replacement = moving + swapped
            if shouldChangeText(in: combined, replacementString: replacement) {
                textStorage?.replaceCharacters(in: combined, with: replacement)
                didChangeText()
                setSelectedRange(NSRange(location: max(0, sel.location - prevLine.length), length: sel.length))
            }
        } else {
            let nextStart = NSMaxRange(linesRange)
            guard nextStart < ns.length else { return }
            let nextLine = ns.lineRange(for: NSRange(location: nextStart, length: 0))
            let combined = NSRange(location: linesRange.location, length: linesRange.length + nextLine.length)
            var moving = ns.substring(with: linesRange)
            var swapped = ns.substring(with: nextLine)
            if !swapped.hasSuffix("\n") {
                swapped += "\n"
                if moving.hasSuffix("\n") { moving.removeLast() }
            }
            let replacement = swapped + moving
            if shouldChangeText(in: combined, replacementString: replacement) {
                textStorage?.replaceCharacters(in: combined, with: replacement)
                didChangeText()
                setSelectedRange(NSRange(location: sel.location + (swapped as NSString).length, length: sel.length))
            }
        }
    }

    /// 現在の行（または選択行）を下に複製する（⌥⇧↓）
    func duplicateLines() {
        let ns = string as NSString
        let sel = selectedRange()
        let linesRange = ns.lineRange(for: sel)
        let block = ns.substring(with: linesRange)
        let insertText = block.hasSuffix("\n") ? block : "\n" + block
        let insertAt = NSMaxRange(linesRange)
        let target = NSRange(location: insertAt, length: 0)
        if shouldChangeText(in: target, replacementString: insertText) {
            textStorage?.replaceCharacters(in: target, with: insertText)
            didChangeText()
            let shift = (insertText as NSString).length
            setSelectedRange(NSRange(location: sel.location + shift, length: sel.length))
        }
    }

    /// 現在の行（または選択行）を削除する（⌃⇧K）
    func deleteLines() {
        let ns = string as NSString
        let linesRange = ns.lineRange(for: selectedRange())
        if shouldChangeText(in: linesRange, replacementString: "") {
            textStorage?.replaceCharacters(in: linesRange, with: "")
            didChangeText()
            setSelectedRange(NSRange(location: min(linesRange.location, (string as NSString).length), length: 0))
        }
    }

    /// カーソル位置の語を選ぶ。すでに語を選んでいれば次の出現箇所へ移る（⌘D）
    func selectWordOrNextOccurrence() {
        let ns = string as NSString
        let sel = selectedRange()
        if sel.length == 0 {
            let wordRange = identifierRange(at: sel.location)
            if wordRange.length > 0 { setSelectedRange(wordRange) }
            return
        }
        let needle = ns.substring(with: sel)
        guard !needle.isEmpty else { return }
        let searchStart = NSMaxRange(sel)
        var found = ns.range(of: needle, options: [], range: NSRange(location: searchStart, length: ns.length - searchStart))
        if found.location == NSNotFound, sel.location > 0 {
            found = ns.range(of: needle, options: [], range: NSRange(location: 0, length: sel.location))
        }
        if found.location != NSNotFound {
            setSelectedRange(found)
            scrollRangeToVisible(found)
        }
    }

    func identifierRange(at location: Int) -> NSRange {
        let ns = string as NSString
        guard ns.length > 0 else { return NSRange(location: location, length: 0) }
        func isIdent(_ c: unichar) -> Bool {
            (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) || c == 0x5F
        }
        var start = min(location, ns.length)
        if start == ns.length || !isIdent(ns.character(at: start)) {
            if start > 0, isIdent(ns.character(at: start - 1)) { start -= 1 } else { return NSRange(location: location, length: 0) }
        }
        var end = start + 1
        while start > 0, isIdent(ns.character(at: start - 1)) { start -= 1 }
        while end < ns.length, isIdent(ns.character(at: end)) { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    private static let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "\"": "\""]

    override func insertText(_ string: Any, replacementRange: NSRange) {
        editor?.hoverPopover.hide()
        guard let typed = string as? String, (typed as NSString).length == 1, replacementRange.location == NSNotFound
        else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }
        let ns = self.string as NSString
        let sel = selectedRange()
        // 選択中に開き括弧・引用符を打ったら選択範囲を囲む
        if let closer = Self.pairs[typed], sel.length > 0 {
            let inner = ns.substring(with: sel)
            super.insertText(typed + inner + closer, replacementRange: sel)
            setSelectedRange(NSRange(location: sel.location + 1, length: (inner as NSString).length))
            editor?.didType(typed)
            return
        }
        let caret = sel.location
        let next = caret < ns.length ? ns.substring(with: NSRange(location: caret, length: 1)) : ""
        // 閉じ括弧を打ったとき、すでに次にあるなら上を通り過ぎる
        if [")", "]", "}", "\""].contains(typed), next == typed, sel.length == 0 {
            setSelectedRange(NSRange(location: caret + 1, length: 0))
            editor?.didType(typed)
            return
        }
        if let closer = Self.pairs[typed], sel.length == 0,
            next.isEmpty || next == " " || next == "\n" || next == ")" || next == "]" || next == "}" || next == ","
        {
            if typed == "\"" {
                let previous = caret > 0 ? ns.character(at: caret - 1) : 0
                // 識別子の直後や、エスケープ中は閉じない
                if previous == 0x5C || (previous != 0 && CharacterSet.alphanumerics.contains(Unicode.Scalar(previous) ?? " ")) {
                    super.insertText(string, replacementRange: replacementRange)
                    editor?.didType(typed)
                    return
                }
            }
            super.insertText(typed + closer, replacementRange: replacementRange)
            setSelectedRange(NSRange(location: caret + 1, length: 0))
            editor?.didType(typed)
            return
        }
        super.insertText(string, replacementRange: replacementRange)
        editor?.didType(typed)
    }

    override func deleteBackward(_ sender: Any?) {
        editor?.hoverPopover.hide()
        let ns = string as NSString
        let caret = selectedRange().location
        if selectedRange().length == 0, caret > 0, caret < ns.length {
            let previous = ns.substring(with: NSRange(location: caret - 1, length: 1))
            let next = ns.substring(with: NSRange(location: caret, length: 1))
            if Self.pairs[previous] == next {
                setSelectedRange(NSRange(location: caret - 1, length: 2))
                super.deleteBackward(sender)
                editor?.didDelete()
                return
            }
        }
        // 行頭の空白は 4 つずつ消す
        if selectedRange().length == 0, caret > 0 {
            let lineStart = ns.lineRange(for: NSRange(location: caret, length: 0)).location
            let before = ns.substring(with: NSRange(location: lineStart, length: caret - lineStart))
            if !before.isEmpty, before.allSatisfy({ $0 == " " }) {
                let remove = before.count % 4 == 0 ? 4 : before.count % 4
                setSelectedRange(NSRange(location: caret - remove, length: remove))
            }
        }
        super.deleteBackward(sender)
        editor?.didDelete()
    }

    override func keyDown(with event: NSEvent) {
        hoverTimer?.cancel()
        editor?.hoverPopover.hide()
        if editor?.handleVimKey(event) == true { return }
        if let editor, editor.completion.isVisible {
            switch event.keyCode {
            case 125: editor.completion.move(1); return  // ↓
            case 126: editor.completion.move(-1); return  // ↑
            case 36, 76: editor.completion.accept(); return  // return
            case 53: editor.completion.hide(); return  // esc
            default: break
            }
        }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == .control, event.keyCode == 49 {  // ⌃Space
            editor?.requestCompletion(explicit: true)
            return
        }
        if mods == .option, event.keyCode == 126 { moveLines(direction: -1); return }  // ⌥↑
        if mods == .option, event.keyCode == 125 { moveLines(direction: 1); return }  // ⌥↓
        if mods == [.option, .shift], event.keyCode == 125 { duplicateLines(); return }  // ⌥⇧↓
        if mods == [.control, .shift], event.charactersIgnoringModifiers?.lowercased() == "k" { deleteLines(); return }  // ⌃⇧K
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "d" { selectWordOrNextOccurrence(); return }  // ⌘D
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if editor?.hoverPopover.isVisible == true {
            editor?.hoverPopover.hide()
        } else if editor?.completion.isVisible == true {
            editor?.completion.hide()
        } else if editor?.hasActivePlaceholders == true {
            editor?.clearPlaceholders()
        } else {
            editor?.requestCompletion(explicit: true)
        }
    }

    // MARK: Mouse & Hover

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        if hypot(point.x - lastHoverPoint.x, point.y - lastHoverPoint.y) < 3 { return }
        lastHoverPoint = point
        hoverTimer?.cancel()
        guard editor?.completion.isVisible != true else { return }
        let idx = characterIndexForInsertion(at: point)
        if editor?.hoverPopover.isHoveringSameRange(idx) == true { return }
        let work = DispatchWorkItem { [weak self] in
            self?.editor?.requestHover(at: idx, explicit: false)
        }
        hoverTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoverTimer?.cancel()
    }

    override func mouseDown(with event: NSEvent) {
        hoverTimer?.cancel()
        editor?.hoverPopover.hide()
        editor?.completion.hide()
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == .command {
            let point = convert(event.locationInWindow, from: nil)
            let index = characterIndexForInsertion(at: point)
            setSelectedRange(NSRange(location: index, length: 0))
            editor?.goToDefinition()
            return
        }
        if mods == .option {
            let point = convert(event.locationInWindow, from: nil)
            let index = characterIndexForInsertion(at: point)
            editor?.requestHover(at: index, explicit: true)
            return
        }
        super.mouseDown(with: event)
        // ドラッグが終わってから戻ってくる
        editor?.vimMouseSelection()
    }

    // MARK: Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let clickIndex = characterIndexForInsertion(at: point)
        if selectedRange().length == 0 || !NSLocationInRange(clickIndex, selectedRange()) {
            setSelectedRange(NSRange(location: clickIndex, length: 0))
        }

        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "") {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }

        add(L("Rewrite with Claude…"), #selector(contextInlineAI))
        add(L("Ask Claude about Selection"), #selector(contextAskClaude))
        if let line = editor?.document?.line(at: clickIndex), editor?.diagnosticMessage(onLine: line) != nil {
            let fixItem = NSMenuItem(title: L("Fix Error with Claude"), action: #selector(contextFixError(_:)), keyEquivalent: "")
            fixItem.target = self
            fixItem.tag = line
            menu.addItem(fixItem)
        }
        menu.addItem(.separator())
        add(L("Go to Definition"), #selector(contextGoToDefinition))
        add(L("Find References"), #selector(contextFindReferences))
        add(L("Quick Help"), #selector(contextQuickHelp))
        add(L("Rename Symbol…"), #selector(contextRenameSymbol))
        menu.addItem(.separator())
        add(L("Toggle Comment"), #selector(contextToggleComment))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("Cut"), action: #selector(cut(_:)), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: L("Copy"), action: #selector(copy(_:)), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: L("Paste"), action: #selector(paste(_:)), keyEquivalent: ""))
        return menu
    }

    @objc private func contextInlineAI() { editor?.inlineAI() }
    @objc private func contextAskClaude() { editor?.askClaudeAboutSelection() }
    @objc private func contextFixError(_ sender: NSMenuItem) { editor?.fixDiagnostic(onLine: sender.tag) }
    @objc private func contextGoToDefinition() { editor?.goToDefinition() }
    @objc private func contextFindReferences() { editor?.findReferences() }
    @objc private func contextQuickHelp() { editor?.quickHelp() }
    @objc private func contextRenameSymbol() { editor?.renameSymbol() }
    @objc private func contextToggleComment() { toggleComment() }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let oldLine = rectForLine(containing: selectedRange().location)
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        // 今いる行の帯を描き直す
        setNeedsDisplay(NSRect(x: 0, y: oldLine.minY, width: bounds.width, height: oldLine.height))
        let newLine = rectForLine(containing: selectedRange().location)
        setNeedsDisplay(NSRect(x: 0, y: newLine.minY, width: bounds.width, height: newLine.height))
        refreshMatchedBrackets()
        editor?.selectionChanged()
    }
}
