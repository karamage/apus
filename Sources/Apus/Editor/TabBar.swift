import AppKit
import ApusCore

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
