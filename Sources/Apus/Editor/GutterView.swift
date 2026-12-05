import AppKit
import ApusCore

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
