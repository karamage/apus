import AppKit
import ApusCore

/// コードを書く面。TextKit 1 を明示して使う（行番号やエラー表示の位置計算が安定していて、軽い）
final class CodeTextView: NSTextView {
    weak var editor: EditorView?
    var currentLineColor = Theme.currentLine

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager, let textContainer, let document = editor?.document else { return }
        // 今いる行
        if selectedRange().length == 0 {
            let lineRect = rectForLine(containing: selectedRange().location)
            currentLineColor.setFill()
            NSRect(x: 0, y: lineRect.minY, width: bounds.width, height: lineRect.height).fill()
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

    private static let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "\"": "\""]

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard let typed = string as? String, (typed as NSString).length == 1, replacementRange.location == NSNotFound
        else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }
        let ns = self.string as NSString
        let caret = selectedRange().location
        let next = caret < ns.length ? ns.substring(with: NSRange(location: caret, length: 1)) : ""
        // 閉じ括弧を打ったとき、すでに次にあるなら上を通り過ぎる
        if [")", "]", "}", "\""].contains(typed), next == typed, selectedRange().length == 0 {
            setSelectedRange(NSRange(location: caret + 1, length: 0))
            editor?.didType(typed)
            return
        }
        if let closer = Self.pairs[typed], selectedRange().length == 0,
            next.isEmpty || next == " " || next == "\n" || next == ")" || next == "]" || next == "}"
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
        if let editor, editor.completion.isVisible {
            switch event.keyCode {
            case 125: editor.completion.move(1); return  // ↓
            case 126: editor.completion.move(-1); return  // ↑
            case 36, 76: editor.completion.accept(); return  // return
            case 53: editor.completion.hide(); return  // esc
            default: break
            }
        }
        if event.keyCode == 49, event.modifierFlags.contains(.control) {  // ⌃Space
            editor?.requestCompletion(explicit: true)
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if editor?.completion.isVisible == true {
            editor?.completion.hide()
        } else {
            editor?.requestCompletion(explicit: true)
        }
    }

    override func mouseDown(with event: NSEvent) {
        editor?.completion.hide()
        if event.modifierFlags.contains(.command) {
            let point = convert(event.locationInWindow, from: nil)
            let index = characterIndexForInsertion(at: point)
            setSelectedRange(NSRange(location: index, length: 0))
            editor?.goToDefinition()
            return
        }
        super.mouseDown(with: event)
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let oldLine = rectForLine(containing: selectedRange().location)
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        // 今いる行の帯を描き直す
        setNeedsDisplay(NSRect(x: 0, y: oldLine.minY, width: bounds.width, height: oldLine.height))
        let newLine = rectForLine(containing: selectedRange().location)
        setNeedsDisplay(NSRect(x: 0, y: newLine.minY, width: bounds.width, height: newLine.height))
        editor?.selectionChanged()
    }
}

/// 行番号の帯。今いる行と、問題のある行を示す
final class GutterView: NSView {
    weak var textView: CodeTextView?
    weak var editor: EditorView?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Theme.ink.setFill()
        bounds.fill()
        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer,
            let document = editor?.document, let scroll = textView.enclosingScrollView
        else { return }
        let visible = scroll.contentView.bounds
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        let chars = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let firstLine = document.line(at: chars.location)
        let lastLine = document.line(at: NSMaxRange(chars))
        let currentLine = document.line(at: textView.selectedRange().location)

        var severities: [Int: DiagnosticSeverity] = [:]
        for d in document.diagnostics {
            let line = d.range.start.line
            severities[line] = min(severities[line] ?? .hint, d.severity)
        }
        for issue in document.buildIssues {
            severities[issue.line - 1] = min(severities[issue.line - 1] ?? .hint, issue.severity)
        }

        let font = Theme.mono(max(9, Theme.codeSize - 2))
        for line in firstLine...max(firstLine, lastLine) where line < document.lineStarts.count {
            let rect = textView.rectForLine(containing: document.lineStarts[line])
            let y = rect.minY - visible.minY
            let isCurrent = line == currentLine
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: isCurrent ? Theme.text : Theme.faint,
            ]
            let number = "\(line + 1)" as NSString
            let size = number.size(withAttributes: attrs)
            let baseline = textView.baselineForLine(containing: document.lineStarts[line]) - visible.minY
            number.draw(at: NSPoint(x: bounds.width - size.width - 14, y: baseline - font.ascender), withAttributes: attrs)
            if let severity = severities[line] {
                Theme.severityColor(severity).setFill()
                NSBezierPath(roundedRect: NSRect(x: 4, y: y + 3, width: 2.5, height: rect.height - 6), xRadius: 1.25, yRadius: 1.25).fill()
            }
        }
    }
}

/// タブ。開いているファイルの並び。未保存は名前の後ろの点で示す
final class TabBar: NSView {
    struct Item { var title: String; var dirty: Bool; var active: Bool; var hasErrors: Bool }
    var items: [Item] = [] { didSet { needsDisplay = true } }
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    private var frames: [NSRect] = []
    private var hoverIndex: Int? { didSet { if hoverIndex != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        Theme.deep.setFill()
        bounds.fill()
        frames = []
        var x: CGFloat = 0
        for (index, item) in items.enumerated() {
            let font = Theme.ui(12, item.active ? .medium : .regular)
            let titleWidth = (item.title as NSString).size(withAttributes: [.font: font]).width
            let width = ceil(titleWidth) + 52
            let rect = NSRect(x: x, y: 0, width: width, height: bounds.height)
            frames.append(rect)
            if item.active {
                Theme.ink.setFill()
                rect.fill()
                Theme.dawn.setFill()
                NSRect(x: rect.minX, y: 0, width: rect.width, height: 1.5).fill()
            } else if hoverIndex == index {
                Theme.hover.setFill()
                rect.fill()
            }
            let color = item.hasErrors ? Theme.error : item.active ? Theme.text : Theme.muted
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let size = (item.title as NSString).size(withAttributes: attrs)
            (item.title as NSString).draw(at: NSPoint(x: x + 16, y: (bounds.height - size.height) / 2), withAttributes: attrs)
            // 右端：未保存の点、ホバー中は閉じる印
            let markRect = NSRect(x: rect.maxX - 26, y: (bounds.height - 14) / 2, width: 14, height: 14)
            if hoverIndex == index || (item.active && !item.dirty) {
                let cross = NSBezierPath()
                let inset = markRect.insetBy(dx: 3.5, dy: 3.5)
                cross.move(to: inset.origin)
                cross.line(to: NSPoint(x: inset.maxX, y: inset.maxY))
                cross.move(to: NSPoint(x: inset.minX, y: inset.maxY))
                cross.line(to: NSPoint(x: inset.maxX, y: inset.minY))
                cross.lineWidth = 1.2
                (hoverIndex == index ? Theme.muted : Theme.faint).setStroke()
                cross.stroke()
            } else if item.dirty {
                Theme.dawn.setFill()
                NSBezierPath(ovalIn: markRect.insetBy(dx: 3.5, dy: 3.5)).fill()
            }
            Theme.ruleSoft.setFill()
            NSRect(x: rect.maxX - 1, y: 8, width: 1, height: bounds.height - 16).fill()
            x += width
        }
        Theme.rule.setFill()
        NSRect(x: x, y: bounds.height - 1, width: bounds.width - x, height: 1).fill()
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hoverIndex = frames.firstIndex { $0.contains(point) }
    }
    override func mouseExited(with event: NSEvent) { hoverIndex = nil }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = frames.firstIndex(where: { $0.contains(point) }) else { return }
        let rect = frames[index]
        if point.x > rect.maxX - 30 || event.buttonNumber == 2 {
            onClose?(index)
        } else {
            onSelect?(index)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = frames.firstIndex(where: { $0.contains(point) }) { onClose?(index) }
    }
}

/// タブ、ガター、テキストをまとめた編集領域
final class EditorView: NSView, NSTextViewDelegate {
    let tabBar = TabBar()
    let scrollView = NSScrollView()
    let gutter = GutterView()
    let textView: CodeTextView
    let layoutManager = NSLayoutManager()
    let completion = CompletionPopup()
    let breadcrumb = label("", font: Theme.ui(11), color: Theme.faint)
    private let emptyState = EmptyEditorView()
    private(set) var document: Document?
    weak var workspace: Workspace?
    var tabs: [Document] = [] { didSet { refreshTabs() } }

    var onActiveDocumentChanged: ((Document?) -> Void)?
    var onSelectionChanged: (() -> Void)?
    var onInlineAI: ((Document, NSRange) -> Void)?
    var onOpenLocation: ((URL, LSPPosition) -> Void)?
    private var completionTask: Task<Void, Never>?
    private var gutterWidth: NSLayoutConstraint!
    private var markedRange: NSRange?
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
        showEmpty(true)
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
        layoutManager.replaceTextStorage(document.storage)
        textView.typingAttributes = Document.baseAttributes
        updateGutterWidth()
        showEmpty(false)
        let selection = NSIntersectionRange(document.selection, NSRange(location: 0, length: document.storage.length))
        textView.setSelectedRange(selection)
        scrollView.contentView.scroll(to: document.scrollOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        window?.makeFirstResponder(textView)
        refreshTabs()
        textView.needsDisplay = true
        gutter.needsDisplay = true
        onActiveDocumentChanged?(document)
    }

    func close(_ document: Document) {
        if document.isDirty {
            let alert = NSAlert()
            alert.messageText = "Save changes to \(document.name)?"
            alert.informativeText = "Your changes will be lost if you close without saving."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Don’t Save")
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
        let prefix = currentPrefix() as NSString
        let caret = textView.selectedRange().location
        var range = NSRange(location: caret - prefix.length, length: prefix.length)
        if let replace = item.replaceRange {
            let lspRange = document.range(of: replace)
            range = NSRange(location: lspRange.location, length: caret - lspRange.location)
        }
        textView.insertText(item.insertText, replacementRange: range)
        if let offset = item.cursorOffset {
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

    func goToDefinition() {
        guard let document, let lsp = workspace?.lsp else { return }
        workspace?.flushChanges(document)
        let position = document.position(at: textView.selectedRange().location)
        Task { @MainActor [weak self] in
            guard let location = await lsp.definition(document.url, at: position) else {
                NSSound.beep()
                return
            }
            self?.onOpenLocation?(location.uri, location.range.start)
        }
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

/// ファイルを開いていないときの面。次にできる操作だけを示す
final class EmptyEditorView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        Theme.ink.setFill()
        bounds.fill()
        let rows: [(String, String)] = [
            ("Open file", "⌘P"), ("Command palette", "⇧⌘P"), ("Ask Claude", "⌘L"), ("Build", "⌘B"), ("Run", "⌘R"),
        ]
        let totalHeight = CGFloat(rows.count) * 28
        var y = (bounds.height - totalHeight) / 2
        let center = bounds.midX
        for (title, key) in rows {
            let left: [NSAttributedString.Key: Any] = [.font: Theme.ui(13), .foregroundColor: Theme.muted]
            let right: [NSAttributedString.Key: Any] = [.font: Theme.mono(12), .foregroundColor: Theme.faint]
            let titleSize = (title as NSString).size(withAttributes: left)
            (title as NSString).draw(at: NSPoint(x: center - 12 - titleSize.width, y: y), withAttributes: left)
            (key as NSString).draw(at: NSPoint(x: center + 12, y: y + 1), withAttributes: right)
            y += 28
        }
    }
}

/// 補完候補。エディタの子ウィンドウとして出し、キー操作はエディタから受ける
final class CompletionPopup: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    weak var editor: EditorView?
    private var panel: NSPanel?
    private let table = NSTableView()
    private var all: [CompletionItem] = []
    private var shown: [(item: CompletionItem, match: FuzzyMatch)] = []
    private var query = ""
    var isVisible: Bool { panel?.isVisible == true }

    func present(items: [CompletionItem], prefix: String, in editor: EditorView) {
        all = items
        filter(with: prefix)
    }

    func filter(with prefix: String) {
        query = prefix
        if prefix.isEmpty {
            shown = all.prefix(200).map { ($0, FuzzyMatch(score: 0, positions: [])) }
        } else {
            shown = Fuzzy.rank(prefix, all, limit: 200) { $0.filterText }
        }
        guard !shown.isEmpty else {
            hide()
            return
        }
        showPanel()
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        table.scrollRowToVisible(0)
    }

    private func showPanel() {
        debugLog("showPanel shown=\(shown.count) window=\(editor?.window != nil)")
        guard let editor, let window = editor.window else { return }
        if panel == nil { buildPanel() }
        guard let panel else { return }
        // 打ちかけの語の頭に、候補の文字の頭を揃える
        let caret = editor.textView.selectedRange().location
        let wordStart = max(0, caret - (query as NSString).length)
        let caretRect = editor.textView.firstRect(forCharacterRange: NSRange(location: wordStart, length: 0), actualRange: nil)
        let rows = min(shown.count, 9)
        let height = CGFloat(rows) * 26 + 10
        let width: CGFloat = 460
        var origin = NSPoint(x: caretRect.minX - 36, y: caretRect.minY - height - 2)
        if origin.y < (window.screen?.visibleFrame.minY ?? 0) { origin.y = caretRect.maxY + 4 }
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    private func buildPanel() {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        let surface = SurfaceView(Theme.raised)
        surface.layer?.cornerRadius = 8
        surface.layer?.borderWidth = 1
        surface.layer?.borderColor = Theme.rule.cgColor
        surface.layer?.masksToBounds = true
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = 26
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.addTableColumn(NSTableColumn(identifier: .init("c")))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        scroll.documentView = table
        surface.addSubview(scroll)
        scroll.pin(to: surface, insets: NSEdgeInsets(top: 5, left: 0, bottom: 5, right: 0))
        panel.contentView = surface
        self.panel = panel
    }

    @objc private func doubleClicked() { accept() }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func move(_ delta: Int) {
        guard !shown.isEmpty else { return }
        let row = max(0, min(shown.count - 1, table.selectedRow + delta))
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func accept() {
        let row = table.selectedRow
        guard shown.indices.contains(row) else { return hide() }
        let item = shown[row].item
        hide()
        editor?.insertCompletion(item)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { CompletionRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = CompletionCell()
        cell.entry = shown[row]
        cell.query = query
        return cell
    }
}

private final class CompletionRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {}
    override func drawBackground(in dirtyRect: NSRect) {
        if isSelected {
            Theme.sky.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
    }
    override var isSelected: Bool { didSet { needsDisplay = true } }
}

private final class CompletionCell: NSView {
    var entry: (item: CompletionItem, match: FuzzyMatch)?
    var query = ""
    override func draw(_ dirtyRect: NSRect) {
        guard let entry else { return }
        let item = entry.item
        let (glyph, color) = Self.badge(item.kind)
        let badgeRect = NSRect(x: 12, y: (bounds.height - 16) / 2, width: 16, height: 16)
        color.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 4, yRadius: 4).fill()
        let badgeAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(9.5, .bold), .foregroundColor: color]
        let glyphSize = (glyph as NSString).size(withAttributes: badgeAttrs)
        (glyph as NSString).draw(at: NSPoint(x: badgeRect.midX - glyphSize.width / 2, y: badgeRect.midY - glyphSize.height / 2), withAttributes: badgeAttrs)

        let labelText = NSMutableAttributedString(string: item.label, attributes: [.font: Theme.mono(12), .foregroundColor: Theme.text])
        let labelUTF16 = item.label.utf16.count
        // 一致位置は filterText に対するもの。label と違うときは label で測り直す
        let positions = item.filterText == item.label ? entry.match.positions : (Fuzzy.match(query, in: item.label)?.positions ?? [])
        do {
            for position in positions where position < labelUTF16 {
                labelText.addAttributes([.foregroundColor: Theme.dawn, .font: Theme.mono(12, .semibold)], range: NSRange(location: position, length: 1))
            }
        }
        let detailAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(11), .foregroundColor: Theme.faint]
        let detailWidth = min(150, (item.detail as NSString).size(withAttributes: detailAttrs).width)
        let labelRect = NSRect(x: 36, y: (bounds.height - 16) / 2, width: bounds.width - 36 - detailWidth - 24, height: 16)
        labelText.draw(with: labelRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        (item.detail as NSString).draw(
            with: NSRect(x: bounds.width - detailWidth - 14, y: (bounds.height - 15) / 2, width: detailWidth, height: 15),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: detailAttrs)
    }

    static func badge(_ kind: CompletionItem.Kind) -> (String, NSColor) {
        switch kind {
        case .method, .function, .constructor: return ("ƒ", Theme.color(for: .function))
        case .variable, .field, .property: return ("v", Theme.color(for: .property))
        case .class, .struct, .interface, .enum, .typeParameter: return ("T", Theme.color(for: .typeName))
        case .keyword: return ("k", Theme.color(for: .keyword))
        case .enumMember, .constant, .value: return ("c", Theme.color(for: .literal))
        case .module: return ("m", Theme.color(for: .attribute))
        case .snippet: return ("{}", Theme.dawn)
        default: return ("·", Theme.muted)
        }
    }
}

func debugLog(_ message: @autoclosure () -> String) {
    guard ProcessInfo.processInfo.environment["APUS_DEBUG"] != nil else { return }
    FileHandle.standardError.write(Data((message() + "\n").utf8))
}
