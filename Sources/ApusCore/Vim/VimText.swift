import Foundation

/// Vim の移動とテキストオブジェクトの計算。位置はすべて UTF-16 のオフセット
struct VimText {
    let s: NSString
    var length: Int { s.length }

    init(_ s: NSString) { self.s = s }

    static let newline: unichar = 0x0A

    func char(_ i: Int) -> unichar { i >= 0 && i < length ? s.character(at: i) : 0 }
    func isNewline(_ i: Int) -> Bool { char(i) == Self.newline }
    func isBlank(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 }

    // MARK: 行

    func lineStart(_ i: Int) -> Int { s.lineRange(for: NSRange(location: min(max(0, i), length), length: 0)).location }

    /// 改行の手前（改行を含まない行末）
    func lineEnd(_ i: Int) -> Int {
        var e = lineStart(i)
        while e < length, !isNewline(e) { e += 1 }
        return e
    }

    /// 改行まで含めた行の範囲
    func lineRange(_ i: Int) -> NSRange { s.lineRange(for: NSRange(location: min(max(0, i), length), length: 0)) }

    func nextLineStart(_ i: Int) -> Int? {
        let e = lineEnd(i)
        return e < length ? e + 1 : nil
    }

    func previousLineStart(_ i: Int) -> Int? {
        let start = lineStart(i)
        return start > 0 ? lineStart(start - 1) : nil
    }

    func firstNonBlank(_ i: Int) -> Int {
        var p = lineStart(i)
        let e = lineEnd(i)
        while p < e, isBlank(char(p)) { p += 1 }
        return p
    }

    func lineIndex(_ i: Int) -> Int {
        var count = 0
        var p = 0
        let limit = min(i, length)
        while p < limit {
            if isNewline(p) { count += 1 }
            p += 1
        }
        return count
    }

    /// 0 始まりの行番号の行頭。範囲外は最後の行
    func startOfLine(number: Int) -> Int {
        var p = 0
        var line = 0
        while line < number, let next = nextLineStart(p) {
            p = next
            line += 1
        }
        return p
    }

    func lastLineStart() -> Int { lineStart(length) }

    /// ノーマルモードのカーソルは改行の上に乗らない（空行を除く）
    func clampNormal(_ i: Int) -> Int {
        let p = min(max(0, i), length)
        let start = lineStart(p)
        let end = lineEnd(p)
        if end == start { return start }
        return min(p, end - 1)
    }

    func indent(_ i: Int) -> String {
        let start = lineStart(i)
        return s.substring(with: NSRange(location: start, length: firstNonBlank(i) - start))
    }

    // MARK: 文字

    func nextChar(_ i: Int) -> Int {
        guard i < length else { return length }
        return NSMaxRange(s.rangeOfComposedCharacterSequence(at: i))
    }

    func previousChar(_ i: Int) -> Int {
        guard i > 0 else { return 0 }
        return s.rangeOfComposedCharacterSequence(at: i - 1).location
    }

    /// 0 空白、1 識別子、2 記号。big は WORD（空白以外ひとまとまり）
    func cls(_ i: Int, big: Bool) -> Int {
        let c = char(i)
        if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || i >= length { return 0 }
        if big { return 1 }
        if c == 0x5F || c >= 0x80 { return 1 }
        if let scalar = Unicode.Scalar(c), CharacterSet.alphanumerics.contains(scalar) { return 1 }
        return 2
    }

    private func isEmptyLine(at i: Int) -> Bool { isNewline(i) && (i == 0 || isNewline(i - 1)) }

    // MARK: 単語の移動

    func wordForward(_ p: Int, big: Bool) -> Int {
        let n = length
        guard p < n else { return n }
        var i = p
        let c = cls(i, big: big)
        if c != 0 { while i < n, cls(i, big: big) == c { i += 1 } }
        while i < n {
            if isNewline(i) {
                i += 1
                if i < n, isNewline(i) { return i }  // 空行は 1 語として止まる
                continue
            }
            if cls(i, big: big) == 0 { i += 1; continue }
            break
        }
        return i
    }

    func wordEnd(_ p: Int, big: Bool) -> Int {
        let n = length
        var i = p + 1
        while i < n, cls(i, big: big) == 0 { i += 1 }
        if i >= n { return max(0, n - 1) }
        let c = cls(i, big: big)
        while i + 1 < n, cls(i + 1, big: big) == c { i += 1 }
        return i
    }

    func wordBackward(_ p: Int, big: Bool) -> Int {
        var i = p - 1
        while i > 0, cls(i, big: big) == 0 {
            if isEmptyLine(at: i) { return i }
            i -= 1
        }
        if i <= 0 { return 0 }
        let c = cls(i, big: big)
        while i > 0, cls(i - 1, big: big) == c { i -= 1 }
        return i
    }

    // MARK: 段落と括弧

    private func isBlankLine(_ start: Int) -> Bool {
        var p = start
        while p < length, !isNewline(p) {
            if !isBlank(char(p)) { return false }
            p += 1
        }
        return true
    }

    func paragraphForward(_ p: Int) -> Int {
        var line = lineStart(p)
        // 今いる空行の並びを抜けてから、次の空行を探す
        while isBlankLine(line), let next = nextLineStart(line) { line = next }
        while let next = nextLineStart(line) {
            line = next
            if isBlankLine(line) { return line }
        }
        return length
    }

    func paragraphBackward(_ p: Int) -> Int {
        var line = lineStart(p)
        while isBlankLine(line), let previous = previousLineStart(line) { line = previous }
        while let previous = previousLineStart(line) {
            line = previous
            if isBlankLine(line) { return line }
        }
        return 0
    }

    static let openers: [unichar: unichar] = [0x28: 0x29, 0x5B: 0x5D, 0x7B: 0x7D, 0x3C: 0x3E]
    static let closers: [unichar: unichar] = [0x29: 0x28, 0x5D: 0x5B, 0x7D: 0x7B, 0x3E: 0x3C]

    /// % の行き先。カーソル位置か、その行でカーソルより後ろにある最初の括弧から対応を探す
    func matchBracket(_ p: Int) -> Int? {
        var i = p
        let end = lineEnd(p)
        while i < end {
            let c = char(i)
            if c != 0x3C, c != 0x3E, Self.openers[c] != nil || Self.closers[c] != nil { break }
            i += 1
        }
        guard i < end else { return nil }
        let c = char(i)
        if let close = Self.openers[c] { return scanForward(from: i + 1, open: c, close: close) }
        if let open = Self.closers[c] { return scanBackward(from: i - 1, open: open, close: c) }
        return nil
    }

    func scanForward(from start: Int, open: unichar, close: unichar) -> Int? {
        var depth = 0
        var i = start
        while i < length {
            let c = char(i)
            if c == open { depth += 1 } else if c == close {
                if depth == 0 { return i }
                depth -= 1
            }
            i += 1
        }
        return nil
    }

    func scanBackward(from start: Int, open: unichar, close: unichar) -> Int? {
        var depth = 0
        var i = start
        while i >= 0 {
            let c = char(i)
            if c == close { depth += 1 } else if c == open {
                if depth == 0 { return i }
                depth -= 1
            }
            i -= 1
        }
        return nil
    }

    // MARK: f t

    func find(_ target: unichar, from p: Int, forward: Bool, till: Bool, count: Int, repeating: Bool) -> Int? {
        var i = p
        let start = lineStart(p)
        let end = lineEnd(p)
        for n in 0..<count {
            if forward {
                // ; で t を繰り返すとき、すぐ手前の同じ文字で足踏みしない
                var j = i + 1 + (till && repeating && n == 0 ? 1 : 0)
                while j < end, char(j) != target { j += 1 }
                guard j < end else { return nil }
                i = j
            } else {
                var j = i - 1 - (till && repeating && n == 0 ? 1 : 0)
                while j >= start, char(j) != target { j -= 1 }
                guard j >= start else { return nil }
                i = j
            }
        }
        if till { return forward ? i - 1 : i + 1 }
        return i
    }

    // MARK: テキストオブジェクト

    func wordObject(_ p: Int, around: Bool, big: Bool) -> NSRange? {
        guard p < length, !isNewline(p) else { return nil }
        let lineS = lineStart(p)
        let lineE = lineEnd(p)
        let c = cls(p, big: big)
        func same(_ i: Int) -> Bool {
            c == 0 ? isBlank(char(i)) : cls(i, big: big) == c
        }
        var start = p
        while start > lineS, same(start - 1) { start -= 1 }
        var end = p + 1
        while end < lineE, same(end) { end += 1 }
        guard around else { return NSRange(location: start, length: end - start) }
        if c == 0 {
            // 空白の上なら、続く単語まで
            if end < lineE {
                let c2 = cls(end, big: big)
                while end < lineE, cls(end, big: big) == c2 { end += 1 }
            }
            return NSRange(location: start, length: end - start)
        }
        let wordEnd = end
        while end < lineE, isBlank(char(end)) { end += 1 }
        if end == wordEnd {
            // 後ろに空白がなければ前の空白を含める
            while start > lineS, isBlank(char(start - 1)) { start -= 1 }
        }
        return NSRange(location: start, length: end - start)
    }

    func quoteObject(_ p: Int, quote: unichar, around: Bool) -> NSRange? {
        let lineS = lineStart(p)
        let lineE = lineEnd(p)
        var quotes: [Int] = []
        var i = lineS
        while i < lineE {
            let c = char(i)
            if c == 0x5C { i += 2; continue }
            if c == quote { quotes.append(i) }
            i += 1
        }
        var pair: (Int, Int)?
        var k = 0
        while k + 1 < quotes.count {
            let (a, b) = (quotes[k], quotes[k + 1])
            if a <= p && p <= b { pair = (a, b); break }
            if pair == nil, a > p { pair = (a, b); break }
            k += 2
        }
        guard let (a, b) = pair else { return nil }
        return around ? NSRange(location: a, length: b - a + 1) : NSRange(location: a + 1, length: b - a - 1)
    }

    func bracketObject(_ p: Int, open: unichar, close: unichar, around: Bool) -> NSRange? {
        let c = char(p)
        let openAt: Int?
        if c == open {
            openAt = p
        } else if c == close {
            openAt = scanBackward(from: p - 1, open: open, close: close)
        } else {
            openAt = scanBackward(from: p - 1, open: open, close: close)
        }
        guard let a = openAt, let b = scanForward(from: a + 1, open: open, close: close) else { return nil }
        if around { return NSRange(location: a, length: b - a + 1) }
        var start = a + 1
        var end = b
        // 複数行のブロックは中の行だけを対象にする
        if isNewline(start) {
            start += 1
            let closingLine = lineStart(b)
            if closingLine > start, s.substring(with: NSRange(location: closingLine, length: b - closingLine))
                .allSatisfy({ $0 == " " || $0 == "\t" })
            {
                end = closingLine
            }
        }
        return NSRange(location: start, length: max(0, end - start))
    }
}
