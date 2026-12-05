import AppKit
import ApusCore

/// ファイルを開いていないときの面。次にできる操作だけを示す
final class EmptyEditorView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        Theme.ink.setFill()
        bounds.fill()
        let rows: [(String, String)] = [
            (L("Open file"), "⌘P"),
            (L("Find in project"), "⇧⌘F"),
            (L("Command palette"), "⇧⌘P"),
            (L("New Swift File"), "⌘N"),
            (L("Ask Claude"), "⌘L"),
            (L("Build"), "⌘B"),
            (L("Run"), "⌘R"),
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
