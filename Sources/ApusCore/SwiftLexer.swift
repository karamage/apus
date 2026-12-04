import Foundation

/// 構文の色分けに使う字句の種類。意味解析はしない（それは sourcekit-lsp の仕事）
public enum TokenKind: UInt8, Sendable {
    case plain
    case keyword
    case declarationKeyword
    case literal  // true, false, nil, self, Self, super
    case typeName
    case function
    case declarationName
    case string
    case stringInterpolation
    case number
    case comment
    case docComment
    case attribute
    case directive
    case `operator`
    case property
}

public struct Token: Equatable, Sendable {
    public var kind: TokenKind
    /// UTF-16 単位。NSTextStorage の NSRange にそのまま使える
    public var location: Int
    public var length: Int

    public init(kind: TokenKind, location: Int, length: Int) {
        self.kind = kind
        self.location = location
        self.length = length
    }

    public var end: Int { location + length }
}

/// 手書きの Swift 字句解析器。1 万行で数 ms に収まるよう、UTF-16 の配列を前から 1 度だけ読む。
/// 文字列補間の中はコードとして読み、ネストしたブロックコメントや raw string も扱う
public struct SwiftLexer {
    static let declarationKeywords: Set<String> = [
        "func", "var", "let", "class", "struct", "enum", "protocol", "extension", "init", "deinit",
        "subscript", "typealias", "associatedtype", "actor", "macro", "case", "import", "operator",
        "precedencegroup",
    ]
    static let keywords: Set<String> = [
        "if", "else", "guard", "switch", "default", "for", "in", "while", "repeat", "return", "break",
        "continue", "fallthrough", "throw", "throws", "rethrows", "try", "catch", "do", "defer", "where",
        "as", "is", "async", "await", "public", "private", "fileprivate", "internal", "open", "package",
        "static", "final", "override", "mutating", "nonmutating", "lazy", "weak", "unowned", "inout",
        "some", "any", "convenience", "required", "optional", "indirect", "dynamic", "get", "set",
        "willSet", "didSet", "nonisolated", "isolated", "consuming", "borrowing", "sending", "each",
        "then", "discard", "Type", "Protocol", "infix", "prefix", "postfix",
    ]
    static let literals: Set<String> = ["true", "false", "nil", "self", "Self", "super"]
    /// 直後の識別子を宣言名として扱うキーワード
    static let namingKeywords: Set<String> = [
        "func", "class", "struct", "enum", "protocol", "actor", "typealias", "associatedtype", "macro",
        "extension",
    ]

    public init() {}

    public func tokenize(_ text: String) -> [Token] {
        tokenize(Array(text.utf16))
    }

    public func tokenize(_ chars: [UInt16]) -> [Token] {
        var state = State(chars: chars)
        state.lexCode(until: nil)
        return state.tokens
    }
}

private struct State {
    let chars: [UInt16]
    var i = 0
    var tokens: [Token] = []
    var previousWord: String? = nil
    var previousSignificant: UInt16 = 0

    init(chars: [UInt16]) {
        self.chars = chars
        tokens.reserveCapacity(chars.count / 4)
    }

    @inline(__always) func peek(_ offset: Int = 0) -> UInt16 {
        let index = i + offset
        return index < chars.count ? chars[index] : 0
    }

    mutating func emit(_ kind: TokenKind, from start: Int) {
        guard i > start else { return }
        tokens.append(Token(kind: kind, location: start, length: i - start))
    }

    /// closeParen が非 nil のときは文字列補間の中。対応する ")" で戻る
    mutating func lexCode(until closeParen: Bool?) {
        var depth = 0
        while i < chars.count {
            let c = peek()
            switch c {
            case 0x20, 0x09, 0x0A, 0x0D:
                i += 1
            case 0x2F where peek(1) == 0x2F:  // //
                lexLineComment()
            case 0x2F where peek(1) == 0x2A:  // /*
                lexBlockComment()
            case 0x22:  // "
                lexString(hashes: 0)
            case 0x23 where isRawStringStart():  // #"
                var hashes = 0
                while peek() == 0x23 { hashes += 1; i += 1 }
                i -= hashes
                lexString(hashes: hashes)
            case 0x23:  // #if, #available, #Preview
                let start = i
                i += 1
                while i < chars.count, isIdentifierChar(peek()) { i += 1 }
                emit(.directive, from: start)
                previousSignificant = 0x23
            case 0x40:  // @
                let start = i
                i += 1
                while i < chars.count, isIdentifierChar(peek()) { i += 1 }
                emit(.attribute, from: start)
                previousSignificant = 0x40
            case 0x30...0x39:
                lexNumber()
            case 0x60:  // `identifier`
                let start = i
                i += 1
                while i < chars.count, peek() != 0x60, peek() != 0x0A { i += 1 }
                if peek() == 0x60 { i += 1 }
                emit(.plain, from: start)
                previousWord = nil
                previousSignificant = 0x60
            case 0x28:  // (
                depth += 1
                i += 1
                previousSignificant = c
                previousWord = nil
            case 0x29:  // )
                if closeParen != nil, depth == 0 { return }
                depth -= 1
                i += 1
                previousSignificant = c
                previousWord = nil
            default:
                if isIdentifierStart(c) {
                    lexIdentifier()
                } else if isOperatorChar(c) {
                    let start = i
                    while i < chars.count, isOperatorChar(peek()) {
                        if peek() == 0x2F, peek(1) == 0x2F || peek(1) == 0x2A { break }
                        i += 1
                    }
                    emit(.operator, from: start)
                    previousSignificant = c
                    previousWord = nil
                } else {
                    i += 1
                    previousSignificant = c
                    previousWord = nil
                }
            }
        }
    }

    func isRawStringStart() -> Bool {
        var offset = 0
        while peek(offset) == 0x23 { offset += 1 }
        return offset > 0 && peek(offset) == 0x22
    }

    mutating func lexLineComment() {
        let start = i
        let isDoc = peek(2) == 0x2F && peek(3) != 0x2F
        while i < chars.count, peek() != 0x0A { i += 1 }
        emit(isDoc ? .docComment : .comment, from: start)
    }

    mutating func lexBlockComment() {
        let start = i
        let isDoc = peek(2) == 0x2A && peek(3) != 0x2F
        i += 2
        var depth = 1
        while i < chars.count, depth > 0 {
            if peek() == 0x2F, peek(1) == 0x2A {
                depth += 1
                i += 2
            } else if peek() == 0x2A, peek(1) == 0x2F {
                depth -= 1
                i += 2
            } else {
                i += 1
            }
        }
        emit(isDoc ? .docComment : .comment, from: start)
    }

    mutating func lexString(hashes: Int) {
        var start = i
        i += hashes
        let multiline = peek() == 0x22 && peek(1) == 0x22 && peek(2) == 0x22
        i += multiline ? 3 : 1
        while i < chars.count {
            let c = peek()
            if c == 0x0A, !multiline {
                break
            }
            if c == 0x5C {  // backslash
                // raw string では \# の形でだけ効く
                var escapeHashes = 0
                while peek(1 + escapeHashes) == 0x23 { escapeHashes += 1 }
                if escapeHashes == hashes {
                    if peek(1 + hashes) == 0x28 {  // \(
                        emit(.string, from: start)
                        let interpolationStart = i
                        i += 2 + hashes
                        emit(.stringInterpolation, from: interpolationStart)
                        lexCode(until: true)
                        if peek() == 0x29 {
                            let closeStart = i
                            i += 1
                            emit(.stringInterpolation, from: closeStart)
                        }
                        start = i
                        continue
                    }
                    i += 2 + hashes
                    continue
                }
                i += 1
                continue
            }
            if c == 0x22 {
                if multiline {
                    if peek(1) == 0x22, peek(2) == 0x22, closesWithHashes(at: i + 3, hashes) {
                        i += 3 + hashes
                        break
                    }
                } else if closesWithHashes(at: i + 1, hashes) {
                    i += 1 + hashes
                    break
                }
            }
            i += 1
        }
        emit(.string, from: start)
        previousSignificant = 0x22
        previousWord = nil
    }

    func closesWithHashes(at index: Int, _ hashes: Int) -> Bool {
        for offset in 0..<hashes {
            let position = index + offset
            if position >= chars.count || chars[position] != 0x23 { return false }
        }
        return true
    }

    mutating func lexNumber() {
        let start = i
        if peek() == 0x30, peek(1) == 0x78 || peek(1) == 0x62 || peek(1) == 0x6F {
            i += 2
            while i < chars.count, isHexDigit(peek()) || peek() == 0x5F { i += 1 }
        } else {
            while i < chars.count, isDigit(peek()) || peek() == 0x5F { i += 1 }
            if peek() == 0x2E, isDigit(peek(1)) {
                i += 1
                while i < chars.count, isDigit(peek()) || peek() == 0x5F { i += 1 }
            }
            if peek() == 0x65 || peek() == 0x45 {
                let save = i
                i += 1
                if peek() == 0x2B || peek() == 0x2D { i += 1 }
                if isDigit(peek()) {
                    while i < chars.count, isDigit(peek()) { i += 1 }
                } else {
                    i = save
                }
            }
        }
        emit(.number, from: start)
        previousSignificant = 0x30
        previousWord = nil
    }

    mutating func lexIdentifier() {
        let start = i
        while i < chars.count, isIdentifierChar(peek()) { i += 1 }
        let word = String(utf16CodeUnits: Array(chars[start..<i]), count: i - start)
        let afterDot = previousSignificant == 0x2E

        let kind: TokenKind
        if !afterDot, SwiftLexer.declarationKeywords.contains(word) {
            kind = .declarationKeyword
        } else if !afterDot, SwiftLexer.keywords.contains(word) {
            kind = .keyword
        } else if SwiftLexer.literals.contains(word), !afterDot || word == "self" {
            kind = .literal
        } else if let previousWord, SwiftLexer.namingKeywords.contains(previousWord) {
            kind = .declarationName
        } else if nextNonSpace() == 0x28 {
            kind = isUppercase(chars[start]) ? .typeName : .function
        } else if isUppercase(chars[start]) {
            kind = .typeName
        } else if afterDot {
            kind = .property
        } else {
            kind = .plain
        }
        emit(kind, from: start)
        previousWord = word
        previousSignificant = 0x61
    }

    func nextNonSpace() -> UInt16 {
        var index = i
        while index < chars.count, chars[index] == 0x20 { index += 1 }
        return index < chars.count ? chars[index] : 0
    }
}

@inline(__always) private func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }
@inline(__always) private func isHexDigit(_ c: UInt16) -> Bool {
    isDigit(c) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66)
}
@inline(__always) private func isUppercase(_ c: UInt16) -> Bool { c >= 0x41 && c <= 0x5A }
@inline(__always) private func isIdentifierStart(_ c: UInt16) -> Bool {
    (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c == 0x24 || c >= 0x80
}
@inline(__always) private func isIdentifierChar(_ c: UInt16) -> Bool { isIdentifierStart(c) || isDigit(c) }
@inline(__always) private func isOperatorChar(_ c: UInt16) -> Bool {
    switch c {
    case 0x2F, 0x3D, 0x2D, 0x2B, 0x21, 0x2A, 0x25, 0x3C, 0x3E, 0x26, 0x7C, 0x5E, 0x7E, 0x3F: return true
    default: return false
    }
}

/// 前回と今回のトークン列を比べ、色を塗り直す必要がある範囲を返す。
/// 1 文字の入力ごとに全文の属性を張り替えると、大きいファイルで入力が引っかかる
public enum TokenDiff {
    public static func dirtyRange(
        old: [Token], new: [Token], editedRange: NSRange, delta: Int
    ) -> NSRange {
        var prefix = 0
        let limit = min(old.count, new.count)
        while prefix < limit, old[prefix] == new[prefix], old[prefix].end <= editedRange.location {
            prefix += 1
        }
        var suffix = 0
        while suffix < limit - prefix {
            let a = old[old.count - 1 - suffix]
            let b = new[new.count - 1 - suffix]
            if a.kind != b.kind || a.length != b.length || a.location + delta != b.location { break }
            if b.location < editedRange.location + editedRange.length { break }
            suffix += 1
        }
        var start = editedRange.location
        var end = editedRange.location + editedRange.length
        if prefix < new.count - suffix {
            start = min(start, new[prefix].location)
            end = max(end, new[new.count - 1 - suffix].end)
        }
        // 前回の位置で塗られていた分も、今回は別の色かもしれない
        if prefix < old.count - suffix {
            start = min(start, old[prefix].location)
            let oldEnd = old[old.count - 1 - suffix].end + delta
            end = max(end, oldEnd)
        }
        start = max(0, start)
        return NSRange(location: start, length: max(0, end - start))
    }
}
