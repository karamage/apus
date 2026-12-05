import AppKit
import ApusCore

/// Claude の返答を描く最小の Markdown。見出し、箇条書き、コードブロック、強調、インラインコードだけを扱う。
/// コードブロックの Swift はエディタと同じ字句解析で色を付け、ファイル参照はクリックで開ける
enum Markdown {
    static let bodySize: CGFloat = 13

    static func render(
        _ source: String,
        files: [String] = [],
        registerCodeBlock: ((String) -> Int)? = nil
    ) -> NSAttributedString {
        let output = NSMutableAttributedString()
        var lines = source.components(separatedBy: "\n")[...]
        var paragraph: [String] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            let text = paragraph.joined(separator: " ")
            output.append(inline(text, font: Theme.ui(bodySize), color: Theme.text, style: bodyStyle(), files: files))
            output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: bodyStyle()]))
            paragraph = []
        }

        while let line = lines.first {
            lines = lines.dropFirst()
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flushParagraph()
                let language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                var code: [String] = []
                while let next = lines.first {
                    lines = lines.dropFirst()
                    if next.trimmingCharacters(in: .whitespaces).hasPrefix("```") { break }
                    code.append(next)
                }
                let joined = code.joined(separator: "\n")
                let blockID = registerCodeBlock?(joined)
                output.append(codeBlock(joined, language: language, blockID: blockID))
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            if let heading = headingLevel(trimmed) {
                flushParagraph()
                let text = String(trimmed.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                let style = bodyStyle()
                style.paragraphSpacingBefore = 10
                let size: CGFloat = heading <= 1 ? 17 : heading == 2 ? 15 : 13.5
                output.append(inline(text, font: Theme.serif(size, .semibold), color: Theme.text, style: style, files: files))
                output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
                continue
            }
            if let (marker, rest, indent) = listItem(line) {
                flushParagraph()
                let style = bodyStyle()
                let level = CGFloat(indent / 2)
                style.headIndent = 18 + level * 14
                style.firstLineHeadIndent = level * 14
                style.tabStops = [NSTextTab(textAlignment: .left, location: 18 + level * 14)]
                style.paragraphSpacing = 3
                let item = NSMutableAttributedString(
                    string: marker + "\t", attributes: [.font: Theme.ui(bodySize), .foregroundColor: Theme.faint, .paragraphStyle: style])
                item.append(inline(rest, font: Theme.ui(bodySize), color: Theme.text, style: style, files: files))
                item.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
                output.append(item)
                continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph()
                let style = bodyStyle()
                style.headIndent = 14
                style.firstLineHeadIndent = 14
                output.append(inline(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces), font: Theme.serifItalic(bodySize + 1), color: Theme.muted, style: style, files: files))
                output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
                continue
            }
            paragraph.append(trimmed)
        }
        flushParagraph()
        // 末尾の改行を 1 つに揃える
        while output.string.hasSuffix("\n\n") { output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1)) }
        return output
    }

    static func bodyStyle() -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.32
        style.paragraphSpacing = 8
        return style
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard hashes > 0, hashes <= 4, line.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    private static func listItem(_ line: String) -> (String, String, Int)? {
        let indent = line.prefix { $0 == " " }.count
        let body = line.dropFirst(indent)
        if body.hasPrefix("- ") || body.hasPrefix("* ") || body.hasPrefix("• ") {
            return ("•", String(body.dropFirst(2)), indent)
        }
        let digits = body.prefix { $0.isNumber }
        if !digits.isEmpty, body.dropFirst(digits.count).hasPrefix(". ") {
            return ("\(digits).", String(body.dropFirst(digits.count + 2)), indent)
        }
        return nil
    }

    static func codeBlock(_ code: String, language: String, blockID: Int? = nil) -> NSAttributedString {
        let output = NSMutableAttributedString()
        if let blockID, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let headerStyle = NSMutableParagraphStyle()
            headerStyle.paragraphSpacingBefore = 2
            headerStyle.paragraphSpacing = 2
            let langLabel = language.isEmpty ? "swift" : language
            output.append(NSAttributedString(
                string: langLabel,
                attributes: [.font: Theme.mono(10, .medium), .foregroundColor: Theme.faint, .paragraphStyle: headerStyle]))
            output.append(NSAttributedString(string: "   ", attributes: [.font: Theme.ui(10), .paragraphStyle: headerStyle]))
            output.append(NSAttributedString(
                string: L("Copy"),
                attributes: [
                    .font: Theme.ui(10.5, .medium), .foregroundColor: Theme.muted,
                    .link: URL(string: "apus-copy:\(blockID)")!, .paragraphStyle: headerStyle,
                ]))
            output.append(NSAttributedString(string: "  ·  ", attributes: [.font: Theme.ui(10), .foregroundColor: Theme.faint, .paragraphStyle: headerStyle]))
            output.append(NSAttributedString(
                string: L("Insert"),
                attributes: [
                    .font: Theme.ui(10.5, .medium), .foregroundColor: Theme.dawn,
                    .link: URL(string: "apus-insert:\(blockID)")!, .paragraphStyle: headerStyle,
                ]))
            output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: headerStyle]))
        }

        let block = NSTextBlock()
        block.backgroundColor = Theme.hex(0x0B1220)
        block.setWidth(12, type: .absoluteValueType, for: .padding)
        block.setWidth(1, type: .absoluteValueType, for: .border)
        block.setBorderColor(Theme.ruleSoft)
        block.setContentWidth(100, type: .percentageValueType)
        let style = NSMutableParagraphStyle()
        style.textBlocks = [block]
        style.lineHeightMultiple = 1.2
        style.paragraphSpacing = 0
        let font = Theme.mono(11.5)
        let text = NSMutableAttributedString(string: code, attributes: [.font: font, .foregroundColor: Theme.text, .paragraphStyle: style])
        if language.isEmpty || language == "swift" {
            for token in SwiftLexer().tokenize(code) where token.kind != .plain {
                let range = NSRange(location: token.location, length: token.length)
                text.addAttribute(.foregroundColor, value: Theme.color(for: token.kind), range: range)
                if token.kind == .comment || token.kind == .docComment {
                    text.addAttribute(.font, value: NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(.italic), size: 11.5) ?? font, range: range)
                }
            }
        }
        let trailing = NSMutableParagraphStyle()
        trailing.paragraphSpacing = 10
        text.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
        let after = NSAttributedString(string: "\n", attributes: [.font: Theme.ui(4), .paragraphStyle: trailing])
        text.append(after)
        output.append(text)
        return output
    }

    /// **太字**、*斜体*、`コード`（プロジェクト内ファイル参照はクリック可能）、[文字](URL)
    static func inline(_ text: String, font: NSFont, color: NSColor, style: NSParagraphStyle, files: [String] = []) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        var buffer = ""
        var index = text.startIndex

        func flush() {
            if !buffer.isEmpty {
                result.append(NSAttributedString(string: buffer, attributes: base))
                buffer = ""
            }
        }

        while index < text.endIndex {
            let rest = text[index...]
            if rest.hasPrefix("`"), let close = rest.dropFirst().firstIndex(of: "`") {
                flush()
                let code = String(rest[rest.index(after: rest.startIndex)..<close])
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: Theme.mono(font.pointSize - 1.5, .medium), .foregroundColor: Theme.dawn,
                    .backgroundColor: Theme.hex(0xFFFFFF, 0.05), .paragraphStyle: style,
                ]
                if !files.isEmpty, let ref = FileReferenceParser.resolve(code, files: files) {
                    let encoded = ref.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ref.path
                    let suffix = ref.line.map { "#\($0)" } ?? ""
                    if let url = URL(string: "apus-open:" + encoded + suffix) {
                        attrs[.link] = url
                        attrs[.foregroundColor] = Theme.sky
                    }
                }
                result.append(NSAttributedString(string: code, attributes: attrs))
                index = text.index(after: close)
                continue
            }
            if rest.hasPrefix("**"), let close = rest.dropFirst(2).range(of: "**") {
                flush()
                let inner = String(rest[rest.index(rest.startIndex, offsetBy: 2)..<close.lowerBound])
                let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
                result.append(inline(inner, font: bold, color: color, style: style, files: files))
                index = close.upperBound
                continue
            }
            if rest.hasPrefix("*"), !rest.hasPrefix("* "), let close = rest.dropFirst().firstIndex(of: "*") {
                flush()
                let inner = String(rest[rest.index(after: rest.startIndex)..<close])
                let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                result.append(inline(inner, font: italic, color: color, style: style, files: files))
                index = text.index(after: close)
                continue
            }
            if rest.hasPrefix("["), let mid = rest.range(of: "]("), let close = rest[mid.upperBound...].firstIndex(of: ")") {
                flush()
                let title = String(rest[rest.index(after: rest.startIndex)..<mid.lowerBound])
                let target = String(rest[mid.upperBound..<close])
                var attrs = base
                attrs[.foregroundColor] = Theme.sky
                if let url = URL(string: target) { attrs[.link] = url }
                result.append(NSAttributedString(string: title, attributes: attrs))
                index = text.index(after: close)
                continue
            }
            buffer.append(text[index])
            index = text.index(after: index)
        }
        flush()
        return result
    }
}
