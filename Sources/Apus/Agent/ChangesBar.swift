import AppKit
import ApusCore

/// Claude が変えたファイルの数と行数。押すと確認画面を開く
final class ChangesBar: NSView {
    var changes: [ProjectSnapshot.Change] = [] { didSet { needsDisplay = true } }
    var onReview: (() -> Void)?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        toolTip = L("Review changes (⇧⌘D)")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard !changes.isEmpty else { return }
        Theme.dawn.withAlphaComponent(0.07).setFill()
        bounds.fill()
        Theme.dawn.withAlphaComponent(0.25).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        var added = 0
        var removed = 0
        for change in changes {
            let stats = LineDiff.stats(LineDiff.diff(old: change.before, new: change.after))
            added += stats.added
            removed += stats.removed
        }
        let count = changes.count
        let title = (count == 1 ? L("1 file changed") : L("{0} files changed", count)) as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12, .medium), .foregroundColor: Theme.text]
        let y = (bounds.height - 15) / 2
        title.draw(at: NSPoint(x: 18, y: y), withAttributes: attrs)
        var x = 18 + title.size(withAttributes: attrs).width + 12
        let plus = "+\(added)" as NSString
        let plusAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(11.5, .medium), .foregroundColor: Theme.ok]
        plus.draw(at: NSPoint(x: x, y: y + 0.5), withAttributes: plusAttrs)
        x += plus.size(withAttributes: plusAttrs).width + 8
        let minus = "−\(removed)" as NSString
        minus.draw(at: NSPoint(x: x, y: y + 0.5), withAttributes: [.font: Theme.mono(11.5, .medium), .foregroundColor: Theme.error])
        let hint = "⇧⌘D" as NSString
        let hintAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(10.5), .foregroundColor: Theme.faint]
        let hintSize = hint.size(withAttributes: hintAttrs)
        hint.draw(at: NSPoint(x: bounds.width - hintSize.width - 18, y: y + 1), withAttributes: hintAttrs)
        let review = L("Review") as NSString
        let reviewAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12, .semibold), .foregroundColor: Theme.dawn]
        let size = review.size(withAttributes: reviewAttrs)
        review.draw(at: NSPoint(x: bounds.width - hintSize.width - size.width - 26, y: y), withAttributes: reviewAttrs)
    }

    override func mouseDown(with event: NSEvent) { if !changes.isEmpty { onReview?() } }
    override func resetCursorRects() { if !changes.isEmpty { addCursorRect(bounds, cursor: .pointingHand) } }
}
