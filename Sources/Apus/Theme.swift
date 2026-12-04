import AppKit
import ApusCore

/// "Dusk" — 日没直後の空。地は黒ではなく深い紺で、アクセントは夜明けの淡い金 1 色だけ。
/// 自分で付けた名前（宣言）だけがその金で光るので、コードの骨格が遠目にも読める
enum Theme {
    static func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }

    // 地
    static let ink = hex(0x121A2B)  // エディタ
    static let deep = hex(0x0E1522)  // サイドバー、パネル
    static let raised = hex(0x18223A)  // 浮いた面（パレット、ポップアップ）
    static let rule = hex(0x232E47)  // 罫線
    static let ruleSoft = hex(0x1B2539)

    // 文字
    static let text = hex(0xDCE2EC)
    static let muted = hex(0x8692AA)
    static let faint = hex(0x4E5B76)

    // 光
    static let dawn = hex(0xF4C77D)
    static let sky = hex(0x8DB4FF)
    static let error = hex(0xFF7A85)
    static let warning = hex(0xFFB067)
    static let ok = hex(0x7BD8B0)

    static let selection = hex(0x8DB4FF, 0.22)
    static let currentLine = hex(0xFFFFFF, 0.028)
    static let hover = hex(0xFFFFFF, 0.045)

    // 書体。どれもシステム書体なので、アプリの大きさは増えない
    static var codeSize: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "codeFontSize")
        return saved > 0 ? CGFloat(saved) : 13
    }()

    static var code: NSFont { NSFont.monospacedSystemFont(ofSize: codeSize, weight: .regular) }
    static var codeMedium: NSFont { NSFont.monospacedSystemFont(ofSize: codeSize, weight: .medium) }
    static var codeItalic: NSFont {
        let descriptor = code.fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: descriptor, size: codeSize) ?? code
    }
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }
    static func ui(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }
    /// 見出しには New York を使う。IDE にセリフ体を置くのは、道具ではなく「書く場所」だと示すため
    static func serif(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(.serif) else { return base }
        return NSFont(descriptor: descriptor, size: size) ?? base
    }
    static func serifItalic(_ size: CGFloat) -> NSFont {
        let font = serif(size)
        let descriptor = font.fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: descriptor, size: size) ?? font
    }

    static func color(for kind: TokenKind) -> NSColor {
        switch kind {
        case .plain: return text
        case .keyword: return hex(0xA9B7FF)
        case .declarationKeyword: return hex(0xA9B7FF)
        case .literal: return hex(0xF49FBC)
        case .typeName: return hex(0x7FDBCA)
        case .function: return hex(0x8DCBFF)
        case .declarationName: return dawn
        case .string: return hex(0xB5D99C)
        case .stringInterpolation: return hex(0xF49FBC)
        case .number: return hex(0xFFB38A)
        case .comment: return hex(0x5E6A84)
        case .docComment: return hex(0x7987A3)
        case .attribute, .directive: return hex(0xE4A6F0)
        case .operator: return hex(0x9AA6BD)
        case .property: return hex(0xCBD5E6)
        }
    }

    static func severityColor(_ severity: DiagnosticSeverity) -> NSColor {
        switch severity {
        case .error: return error
        case .warning: return warning
        case .information, .hint: return sky
        }
    }

    static func symbol(_ name: String, _ size: CGFloat = 12, _ weight: NSFont.Weight = .regular) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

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
            let attrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(11), .foregroundColor: Theme.faint]
            let size = (keyHint as NSString).size(withAttributes: attrs)
            (keyHint as NSString).draw(at: NSPoint(x: x + 10, y: (bounds.height - size.height) / 2), withAttributes: attrs)
        }
    }
}

extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}

func label(_ text: String, font: NSFont = Theme.ui(12), color: NSColor = Theme.text) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = font
    field.textColor = color
    field.translatesAutoresizingMaskIntoConstraints = false
    field.lineBreakMode = .byTruncatingTail
    field.maximumNumberOfLines = 1
    field.cell?.truncatesLastVisibleLine = true
    return field
}

extension NSView {
    func pin(to other: NSView, insets: NSEdgeInsets = NSEdgeInsetsZero) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -insets.right),
            topAnchor.constraint(equalTo: other.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -insets.bottom),
        ])
    }
}

/// いま使っている物理メモリ（Activity Monitor の「メモリ」列と同じ phys_footprint）
enum MemoryGauge {
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1_048_576
    }
}
