import AppKit
import ApusCore

/// 層を持つ単色の面。drawRect を呼ばずに背景を塗るので軽い
class SurfaceView: NSView {
    init(_ color: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    var color: NSColor = .clear {
        didSet { layer?.backgroundColor = color.cgColor }
    }
}

/// 1px の罫線
final class RuleView: NSView {
    init(_ color: NSColor = Theme.rule) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// 文字とアイコンだけの平たいボタン。押せることはホバーの面と文字色で示す
final class FlatButton: NSControl {
    var title: String { didSet { needsDisplay = true; invalidateIntrinsicContentSize() } }
    var symbol: String? { didSet { needsDisplay = true; invalidateIntrinsicContentSize() } }
    var tint: NSColor = Theme.muted { didSet { needsDisplay = true } }
    var hoverTint: NSColor = Theme.text
    var labelFont: NSFont = Theme.ui(12, .medium)
    var keyHint: String?
    var isProminent = false { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    init(_ title: String, symbol: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.symbol = symbol
        onClick = action
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityRole(.button)
        setAccessibilityLabel(title.isEmpty ? symbol : title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        var width: CGFloat = 16
        if symbol != nil { width += 14 }
        if !title.isEmpty {
            width += (title as NSString).size(withAttributes: [.font: labelFont]).width
            if symbol != nil { width += 6 }
        }
        if let keyHint {
            width += (keyHint as NSString).size(withAttributes: [.font: Theme.ui(11)]).width + 10
        }
        return NSSize(width: ceil(width), height: 26)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { if isEnabled { pressed = true } }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside, isEnabled { onClick?() }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override var acceptsFirstResponder: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        if isProminent {
            Theme.dawn.withAlphaComponent(pressed ? 0.24 : hovering ? 0.18 : 0.12).setFill()
            path.fill()
        } else if hovering || pressed {
            (pressed ? Theme.hex(0xFFFFFF, 0.08) : Theme.hover).setFill()
            path.fill()
        }
        let color: NSColor = !isEnabled ? Theme.faint : isProminent ? Theme.dawn : hovering ? hoverTint : tint
        var x: CGFloat = 8
        if let symbol, let image = Theme.symbol(symbol, 12, .medium) {
            let tinted = image.tinted(color)
            let size = tinted.size
            tinted.draw(in: NSRect(x: x + (14 - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
            x += 14 + (title.isEmpty ? 0 : 6)
        }
        if !title.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: color]
            let size = (title as NSString).size(withAttributes: attrs)
            (title as NSString).draw(at: NSPoint(x: x, y: (bounds.height - size.height) / 2), withAttributes: attrs)
            x += size.width
        }
        if let keyHint {
            let hintColor = isProminent ? Theme.dawn.withAlphaComponent(0.7) : Theme.faint
            let attrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(10.5, .medium), .foregroundColor: hintColor]
            let size = (keyHint as NSString).size(withAttributes: attrs)
            (keyHint as NSString).draw(at: NSPoint(x: x + 8, y: (bounds.height - size.height) / 2), withAttributes: attrs)
        }
    }
}
