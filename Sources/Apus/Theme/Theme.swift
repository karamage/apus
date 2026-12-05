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
