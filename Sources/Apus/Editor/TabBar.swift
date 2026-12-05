import AppKit
import ApusCore

/// タブ。開いているファイルの並び。多く開いても横スクロールでき、右クリックメニューも使える
final class TabBar: NSView {
    struct Item { var title: String; var dirty: Bool; var active: Bool; var hasErrors: Bool }
    var items: [Item] = [] {
        didSet {
            recomputeFrames()
            ensureActiveVisible()
            needsDisplay = true
        }
    }
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onCloseOthers: ((Int) -> Void)?
    var onCloseAll: (() -> Void)?
    var onRevealInFinder: ((Int) -> Void)?
    var onCopyPath: ((Int) -> Void)?
    var onAttachToClaude: ((Int) -> Void)?

    private var frames: [NSRect] = []
    private var totalWidth: CGFloat = 0
    private var scrollOffset: CGFloat = 0
    private var hoverIndex: Int? { didSet { if hoverIndex != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        clampScroll()
    }

    private func recomputeFrames() {
        frames = []
        var x: CGFloat = 0
        for item in items {
            let font = Theme.ui(12, item.active ? .medium : .regular)
            let titleWidth = (item.title as NSString).size(withAttributes: [.font: font]).width
            let width = ceil(titleWidth) + 52
            frames.append(NSRect(x: x, y: 0, width: width, height: max(bounds.height, 34)))
            x += width
        }
        totalWidth = x
        clampScroll()
    }

    private func clampScroll() {
        let maxOffset = max(0, totalWidth - bounds.width)
        scrollOffset = max(0, min(maxOffset, scrollOffset))
    }

    private func ensureActiveVisible() {
        guard let activeIndex = items.firstIndex(where: \.active), frames.indices.contains(activeIndex) else { return }
        let rect = frames[activeIndex]
        if rect.minX < scrollOffset {
            scrollOffset = rect.minX
        } else if rect.maxX > scrollOffset + bounds.width, bounds.width > 0 {
            scrollOffset = rect.maxX - bounds.width
        }
        clampScroll()
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.deep.setFill()
        bounds.fill()
        if frames.count != items.count { recomputeFrames() }

        for (index, item) in items.enumerated() {
            let raw = frames[index]
            let rect = NSRect(x: raw.minX - scrollOffset, y: 0, width: raw.width, height: bounds.height)
            if rect.maxX < 0 || rect.minX > bounds.width { continue }
            if item.active {
                Theme.ink.setFill()
                rect.fill()
                Theme.dawn.setFill()
                NSRect(x: rect.minX, y: 0, width: rect.width, height: 1.5).fill()
            } else if hoverIndex == index {
                Theme.hover.setFill()
                rect.fill()
            }
            let font = Theme.ui(12, item.active ? .medium : .regular)
            let color = item.hasErrors ? Theme.error : item.active ? Theme.text : Theme.muted
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let size = (item.title as NSString).size(withAttributes: attrs)
            (item.title as NSString).draw(at: NSPoint(x: rect.minX + 16, y: (bounds.height - size.height) / 2), withAttributes: attrs)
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
        }
        let trailingX = max(0, totalWidth - scrollOffset)
        Theme.rule.setFill()
        if trailingX < bounds.width {
            NSRect(x: trailingX, y: bounds.height - 1, width: bounds.width - trailingX, height: 1).fill()
        }
        // スクロール可能なときの繊細なフェード端
        if scrollOffset > 0 {
            Theme.dawn.withAlphaComponent(0.35).setFill()
            NSRect(x: 0, y: 6, width: 2, height: bounds.height - 12).fill()
        }
        if scrollOffset + bounds.width < totalWidth - 1 {
            Theme.dawn.withAlphaComponent(0.35).setFill()
            NSRect(x: bounds.width - 2, y: 6, width: 2, height: bounds.height - 12).fill()
        }
    }

    private func indexAt(_ point: NSPoint) -> Int? {
        let shifted = NSPoint(x: point.x + scrollOffset, y: point.y)
        return frames.firstIndex { $0.contains(shifted) }
    }

    override func scrollWheel(with event: NSEvent) {
        guard totalWidth > bounds.width else { return }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? -event.scrollingDeltaX : -event.scrollingDeltaY
        scrollOffset += delta
        clampScroll()
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        hoverIndex = indexAt(convert(event.locationInWindow, from: nil))
    }
    override func mouseExited(with event: NSEvent) { hoverIndex = nil }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = indexAt(point) else { return }
        let rect = frames[index].offsetBy(dx: -scrollOffset, dy: 0)
        if point.x > rect.maxX - 30 || event.buttonNumber == 2 {
            onClose?(index)
        } else {
            onSelect?(index)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        if let index = indexAt(convert(event.locationInWindow, from: nil)) { onClose?(index) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let index = indexAt(convert(event.locationInWindow, from: nil)) else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        add(L("Close Tab"), #selector(menuClose(_:)))
        if items.count > 1 { add(L("Close Other Tabs"), #selector(menuCloseOthers(_:))) }
        add(L("Close All Tabs"), #selector(menuCloseAll(_:)))
        menu.addItem(.separator())
        add(L("Add to Claude Context"), #selector(menuAttachClaude(_:)))
        add(L("Copy Relative Path"), #selector(menuCopyPath(_:)))
        add(L("Reveal in Finder"), #selector(menuReveal(_:)))
        return menu
    }

    @objc private func menuClose(_ sender: NSMenuItem) { onClose?(sender.tag) }
    @objc private func menuCloseOthers(_ sender: NSMenuItem) { onCloseOthers?(sender.tag) }
    @objc private func menuCloseAll(_ sender: NSMenuItem) { onCloseAll?() }
    @objc private func menuAttachClaude(_ sender: NSMenuItem) { onAttachToClaude?(sender.tag) }
    @objc private func menuCopyPath(_ sender: NSMenuItem) { onCopyPath?(sender.tag) }
    @objc private func menuReveal(_ sender: NSMenuItem) { onRevealInFinder?(sender.tag) }
}
