import Foundation

/// Swift ファイル内の宣言シンボル。LSP を待たずに即座にアウトラインとパンくずを作る
public struct SwiftSymbol: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case `struct`, `class`, actor, `enum`, `protocol`, `extension`
        case function, initializer, property, `case`, `typealias`

        public var badge: String {
            switch self {
            case .struct: return "S"
            case .class: return "C"
            case .actor: return "A"
            case .enum: return "E"
            case .protocol: return "P"
            case .extension: return "+"
            case .function, .initializer: return "ƒ"
            case .property: return "v"
            case .case: return "c"
            case .typealias: return "T"
            }
        }

        public var isContainer: Bool {
            switch self {
            case .struct, .class, .actor, .enum, .protocol, .extension: return true
            default: return false
            }
        }
    }

    public var name: String
    public var kind: Kind
    /// 0 始まりの開始行
    public var line: Int
    /// 0 始まりの終了行（ブロックが無い宣言は line と同じ）
    public var endLine: Int
    /// 親の型や extension の名前
    public var container: String?

    public init(name: String, kind: Kind, line: Int, endLine: Int, container: String? = nil) {
        self.name = name
        self.kind = kind
        self.line = line
        self.endLine = endLine
        self.container = container
    }

    public var qualifiedName: String {
        if let container, !container.isEmpty { return "\(container).\(name)" }
        return name
    }
}

public enum SwiftSymbols {
    /// 字句解析と波括弧の深さから、宣言シンボルとスコープ範囲を抽出する
    public static func extract(from source: String) -> [SwiftSymbol] {
        let chars = Array(source.utf16)
        guard !chars.isEmpty else { return [] }
        let tokens = SwiftLexer().tokenize(chars)

        // UTF-16 オフセットから 0 始まり行番号へ変換するための配列
        var lineStarts = [0]
        for idx in chars.indices where chars[idx] == 0x0A {
            lineStarts.append(idx + 1)
        }
        func line(at offset: Int) -> Int {
            var low = 0
            var high = lineStarts.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if lineStarts[mid] <= offset { low = mid } else { high = mid - 1 }
            }
            return low
        }
        func text(of token: Token) -> String {
            String(utf16CodeUnits: Array(chars[token.location..<token.end]), count: token.length)
        }

        // 文字列やコメント内の波括弧を無視するため、文字位置がスキップ対象かを調べる
        var ignoredRanges: [(Int, Int)] = []
        for token in tokens where token.kind == .string || token.kind == .comment || token.kind == .docComment {
            ignoredRanges.append((token.location, token.end))
        }
        var ignoredCursor = 0
        func isIgnored(_ pos: Int) -> Bool {
            while ignoredCursor < ignoredRanges.count, ignoredRanges[ignoredCursor].1 <= pos {
                ignoredCursor += 1
            }
            if ignoredCursor < ignoredRanges.count {
                let r = ignoredRanges[ignoredCursor]
                return pos >= r.0 && pos < r.1
            }
            return false
        }

        // 各波括弧 { / } の位置と深さを前計算
        struct BraceEvent { var pos: Int; var isOpen: Bool }
        var braces: [BraceEvent] = []
        for pos in chars.indices {
            let c = chars[pos]
            if (c == 0x7B || c == 0x7D), !isIgnored(pos) {
                braces.append(BraceEvent(pos: pos, isOpen: c == 0x7B))
            }
        }

        // 開き波括弧 -> 対応する閉じ波括弧のマップ
        var matchingClose: [Int: Int] = [:]
        var braceStack: [Int] = []
        for event in braces {
            if event.isOpen {
                braceStack.append(event.pos)
            } else if let open = braceStack.popLast() {
                matchingClose[open] = event.pos
            }
        }

        // 指定位置より後の最初の { を見つける（同じ宣言内、次の宣言キーワードの手前）
        func nextOpenBrace(after pos: Int, limit: Int) -> Int? {
            // 二分探索で pos 以降の最初の brace を探す
            var low = 0
            var high = braces.count
            while low < high {
                let mid = (low + high) / 2
                if braces[mid].pos < pos { low = mid + 1 } else { high = mid }
            }
            if low < braces.count, braces[low].pos < limit {
                return braces[low].isOpen ? braces[low].pos : nil
            }
            return nil
        }

        // 関数・イニシャライザの引数ラベルを簡易的に取得する: func apply(_ change: Change) -> apply(_:)
        func extractSignatureName(base: String, after pos: Int, limit: Int) -> String {
            var idx = pos
            while idx < limit, chars[idx] == 0x20 || chars[idx] == 0x09 { idx += 1 }
            // ジェネリクス <...> を飛ばす
            if idx < limit, chars[idx] == 0x3C {
                var angle = 1
                idx += 1
                while idx < limit, angle > 0 {
                    if chars[idx] == 0x3C { angle += 1 }
                    else if chars[idx] == 0x3E { angle -= 1 }
                    idx += 1
                }
                while idx < limit, chars[idx] == 0x20 || chars[idx] == 0x09 { idx += 1 }
            }
            guard idx < limit, chars[idx] == 0x28 else { return base }  // (
            var depth = 1
            idx += 1
            var labels: [String] = []
            var currentParamStart = idx
            var sawNonSpace = false
            func recordParam(end: Int) {
                var s = currentParamStart
                while s < end, chars[s] == 0x20 || chars[s] == 0x09 || chars[s] == 0x0A { s += 1 }
                guard s < end else { return }
                // 属性 @escaping などをスキップしないでも最初の識別子を読む
                var e = s
                while e < end, isIdent(chars[e]) { e += 1 }
                if e > s {
                    let word = String(utf16CodeUnits: Array(chars[s..<e]), count: e - s)
                    labels.append(word + ":")
                }
            }
            while idx < limit, depth > 0 {
                let c = chars[idx]
                if c == 0x28 || c == 0x5B || c == 0x3C { depth += 1 }
                else if c == 0x29 || c == 0x5D || c == 0x3E {
                    depth -= 1
                    if depth == 0 {
                        if sawNonSpace { recordParam(end: idx) }
                        break
                    }
                } else if c == 0x2C, depth == 1 {
                    recordParam(end: idx)
                    currentParamStart = idx + 1
                    sawNonSpace = false
                } else if c != 0x20 && c != 0x09 && c != 0x0A {
                    sawNonSpace = true
                }
                idx += 1
            }
            return "\(base)(\(labels.joined()))"
        }

        // 現在囲まれているスコープ（container スタック）
        struct Scope {
            var name: String
            var isContainer: Bool
            var closePos: Int
        }
        var scopes: [Scope] = []
        var symbols: [SwiftSymbol] = []

        var ti = 0
        while ti < tokens.count {
            let token = tokens[ti]
            while let top = scopes.last, token.location > top.closePos {
                scopes.removeLast()
            }
            guard token.kind == .declarationKeyword else {
                ti += 1
                continue
            }
            let kw = text(of: token)
            let insideFunction = scopes.contains { !$0.isContainer }

            let kind: SwiftSymbol.Kind?
            switch kw {
            case "struct": kind = .struct
            case "class": kind = .class
            case "actor": kind = .actor
            case "enum": kind = .enum
            case "protocol": kind = .protocol
            case "extension": kind = .extension
            case "func": kind = .function
            case "init": kind = .initializer
            case "typealias": kind = .typealias
            case "var", "let":
                // ローカル変数はアウトラインに出さない（トップレベルか型直下だけ）
                kind = insideFunction ? nil : .property
            case "case":
                // switch 文の case は除外し、enum 直下だけ拾う
                kind = (!insideFunction && scopes.last?.isContainer == true) ? .case : nil
            default: kind = nil
            }
            guard let kind else {
                ti += 1
                continue
            }

            let startLine = line(at: token.location)
            let containerName = scopes.last(where: \.isContainer)?.name

            var name: String
            var nameEndPos = token.end
            if kind == .initializer {
                name = "init"
                if nameEndPos < chars.count, chars[nameEndPos] == 0x3F || chars[nameEndPos] == 0x21 {
                    name.append(chars[nameEndPos] == 0x3F ? "?" : "!")
                    nameEndPos += 1
                }
                name = extractSignatureName(base: name, after: nameEndPos, limit: min(chars.count, nameEndPos + 400))
            } else {
                guard ti + 1 < tokens.count else {
                    ti += 1
                    continue
                }
                let next = tokens[ti + 1]
                // 改行をまたいで別文になったケースを弾く
                if line(at: next.location) > startLine + 1 {
                    ti += 1
                    continue
                }
                let rawName = text(of: next)
                guard !rawName.isEmpty, next.kind != .comment, next.kind != .docComment, next.kind != .string else {
                    ti += 1
                    continue
                }
                nameEndPos = next.end
                if kind == .function {
                    name = extractSignatureName(base: rawName, after: nameEndPos, limit: min(chars.count, nameEndPos + 400))
                } else {
                    name = rawName
                }
                ti += 1
            }

            // 次の行かスコープ終わりまでに開き波括弧があるか探す（型・関数・イニシャライザ）
            var endLine = startLine
            if kind.isContainer || kind == .function || kind == .initializer {
                let searchLimit = scopes.last?.closePos ?? chars.count
                // 次の宣言や最大 600 文字以内に { があれば本体ありとみなす
                if let openPos = nextOpenBrace(after: nameEndPos, limit: min(searchLimit, nameEndPos + 600)),
                    let closePos = matchingClose[openPos]
                {
                    endLine = line(at: closePos)
                    scopes.append(Scope(name: name, isContainer: kind.isContainer, closePos: closePos))
                }
            }

            symbols.append(SwiftSymbol(name: name, kind: kind, line: startLine, endLine: endLine, container: containerName))
            ti += 1
        }
        return symbols
    }

    /// 指定行（0 始まり）を囲むシンボルの階層（外から内へ）を返す
    public static func enclosing(atLine line: Int, in symbols: [SwiftSymbol]) -> [SwiftSymbol] {
        symbols
            .filter { $0.line <= line && line <= $0.endLine && ($0.kind.isContainer || $0.kind == .function || $0.kind == .initializer) }
            .sorted { lhs, rhs in
                if lhs.line != rhs.line { return lhs.line < rhs.line }
                return (lhs.endLine - lhs.line) > (rhs.endLine - rhs.line)
            }
    }

    private static func isIdent(_ c: UInt16) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) || c == 0x5F
    }
}

/// カーソル位置の前後にある括弧 `()`, `[]`, `{}` の対応相手を探す
public enum BracketMatcher {
    private static let opens: [UInt16: UInt16] = [0x28: 0x29, 0x5B: 0x5D, 0x7B: 0x7D]
    private static let closes: [UInt16: UInt16] = [0x29: 0x28, 0x5D: 0x5B, 0x7D: 0x7B]

    public static func findMatch(in source: String, at caret: Int) -> (open: Int, close: Int)? {
        let chars = Array(source.utf16)
        guard !chars.isEmpty else { return nil }
        // カーソル直前または直後の括弧を優先して探す
        let candidates = [caret - 1, caret].filter { $0 >= 0 && $0 < chars.count }
        for index in candidates {
            let c = chars[index]
            if let target = opens[c] {
                if let match = scanForward(chars: chars, from: index, open: c, close: target) {
                    return (index, match)
                }
            } else if let target = closes[c] {
                if let match = scanBackward(chars: chars, from: index, open: target, close: c) {
                    return (match, index)
                }
            }
        }
        return nil
    }

    private static func scanForward(chars: [UInt16], from start: Int, open: UInt16, close: UInt16) -> Int? {
        var depth = 0
        var inString = false
        let limit = min(chars.count, start + 20_000)
        var i = start
        while i < limit {
            let c = chars[i]
            if c == 0x22, i == 0 || chars[i - 1] != 0x5C { inString.toggle() }
            else if !inString {
                if c == open { depth += 1 }
                else if c == close {
                    depth -= 1
                    if depth == 0 { return i }
                }
            }
            i += 1
        }
        return nil
    }

    private static func scanBackward(chars: [UInt16], from start: Int, open: UInt16, close: UInt16) -> Int? {
        var depth = 0
        var inString = false
        let limit = max(0, start - 20_000)
        var i = start
        while i >= limit {
            let c = chars[i]
            if c == 0x22, i == 0 || chars[i - 1] != 0x5C { inString.toggle() }
            else if !inString {
                if c == close { depth += 1 }
                else if c == open {
                    depth -= 1
                    if depth == 0 { return i }
                }
            }
            if i == 0 { break }
            i -= 1
        }
        return nil
    }
}
