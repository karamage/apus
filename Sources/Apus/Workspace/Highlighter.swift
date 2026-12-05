import AppKit
import ApusCore
import CoreServices

/// 色分け。テキストが変わるたびに全文を字句解析し（速い）、色を塗り直すのは前回と違う区間だけ（遅い操作）
@MainActor
final class Highlighter: NSObject, NSTextStorageDelegate {
    private var tokens: [Token] = []
    private let lexer = SwiftLexer()

    func attach(to storage: NSTextStorage) {
        storage.delegate = self
        tokens = lexer.tokenize(storage.string)
        paint(storage, range: NSRange(location: 0, length: storage.length), tokens: tokens)
    }

    func refreshAll(_ storage: NSTextStorage) {
        storage.beginEditing()
        storage.addAttributes(Document.baseAttributes, range: NSRange(location: 0, length: storage.length))
        paint(storage, range: NSRange(location: 0, length: storage.length), tokens: tokens)
        storage.endEditing()
    }

    nonisolated func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            let newTokens = lexer.tokenize(textStorage.string)
            let dirty = TokenDiff.dirtyRange(old: tokens, new: newTokens, editedRange: editedRange, delta: delta)
            tokens = newTokens
            let clamped = NSIntersectionRange(dirty, NSRange(location: 0, length: textStorage.length))
            paint(textStorage, range: clamped, tokens: newTokens)
        }
    }

    private func paint(_ storage: NSTextStorage, range: NSRange, tokens: [Token]) {
        guard range.length > 0 else { return }
        storage.addAttributes([.foregroundColor: Theme.text, .font: Theme.code], range: range)
        // 範囲の頭にかかるトークンを二分探索で探す
        var low = 0
        var high = tokens.count
        while low < high {
            let mid = (low + high) / 2
            if tokens[mid].end <= range.location { low = mid + 1 } else { high = mid }
        }
        let end = range.location + range.length
        var index = low
        let italic = Theme.codeItalic
        let medium = Theme.codeMedium
        while index < tokens.count, tokens[index].location < end {
            let token = tokens[index]
            index += 1
            if token.kind == .plain { continue }
            let tokenRange = NSIntersectionRange(NSRange(location: token.location, length: token.length), range)
            guard tokenRange.length > 0 else { continue }
            storage.addAttribute(.foregroundColor, value: Theme.color(for: token.kind), range: tokenRange)
            switch token.kind {
            case .comment, .docComment: storage.addAttribute(.font, value: italic, range: tokenRange)
            case .declarationName, .declarationKeyword: storage.addAttribute(.font, value: medium, range: tokenRange)
            default: break
            }
        }
    }
}
