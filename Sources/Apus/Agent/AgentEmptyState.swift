import AppKit
import ApusCore

/// まだ何も聞いていないときの面。最初の一言の例を出す
final class AgentEmptyState: NSView {
    var onSuggestion: ((String) -> Void)?
    private var rows: [(String, NSRect)] = []
    private var hover: Int? { didSet { if hover != oldValue { needsDisplay = true } } }
    private let suggestions = [
        L("Explain how this project is structured"),
        L("Find and fix the build errors"),
        L("Write tests for the open file"),
        L("Refactor the selection to use async/await"),
    ]
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let width = bounds.width - 40
        let intro = L("Claude reads your project, edits files, and runs swift build. Every change lands here as a diff you can keep or revert.") as NSString
        let introStyle = NSMutableParagraphStyle()
        introStyle.lineHeightMultiple = 1.3
        let introAttrs: [NSAttributedString.Key: Any] = [.font: Theme.serif(14), .foregroundColor: Theme.muted, .paragraphStyle: introStyle]
        let introRect = intro.boundingRect(with: NSSize(width: width, height: 200), options: [.usesLineFragmentOrigin], attributes: introAttrs)
        var y: CGFloat = 26
        intro.draw(with: NSRect(x: 20, y: y, width: width, height: introRect.height), options: [.usesLineFragmentOrigin], attributes: introAttrs)
        y += introRect.height + 22
        rows = []
        for (index, text) in suggestions.enumerated() {
            let rect = NSRect(x: 12, y: y, width: bounds.width - 24, height: 30)
            rows.append((text, rect))
            if hover == index {
                Theme.hover.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            }
            let attrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12.5), .foregroundColor: hover == index ? Theme.text : Theme.muted]
            (text as NSString).draw(at: NSPoint(x: rect.minX + 8, y: rect.minY + 7), withAttributes: attrs)
            y += 30
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hover = rows.firstIndex { $0.1.contains(point) }
    }
    override func mouseExited(with event: NSEvent) { hover = nil }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let row = rows.first(where: { $0.1.contains(point) }) { onSuggestion?(row.0) }
    }
}
