import Foundation
import Testing
@testable import ApusCore

/// テキストビューの代わり。エンジンの返す効果をそのまま適用する
private final class Buffer {
    let engine = VimEngine()
    var text: NSMutableString
    var selection: NSRange
    var undoStack: [(String, NSRange)] = []
    var log: [VimEffect] = []

    /// | をカーソル位置として書く
    init(_ marked: String) {
        let ns = marked as NSString
        let caret = ns.range(of: "|").location
        text = NSMutableString(string: ns.replacingOccurrences(of: "|", with: ""))
        selection = NSRange(location: caret == NSNotFound ? 0 : caret, length: 0)
    }

    /// キー列を送る。<esc> <cr> <bs> <c-x> が使える。挿入モード中の文字はテキストビューのように直接挿入する
    @discardableResult
    func keys(_ input: String) -> Buffer {
        var rest = Substring(input)
        while let first = rest.first {
            var key: VimKey
            if first == "<", let close = rest.firstIndex(of: ">") {
                let name = rest[rest.index(after: rest.startIndex)..<close]
                rest = rest[rest.index(after: close)...]
                switch name {
                case "esc": key = .escape
                case "cr": key = .enter
                case "bs": key = .backspace
                default: key = .ctrl(name.last!)
                }
            } else {
                key = .char(first)
                rest = rest.dropFirst()
            }
            if engine.mode == .insert, key != .escape {
                if case .char(let c) = key {
                    text.replaceCharacters(in: selection, with: String(c))
                    selection = NSRange(location: selection.location + (String(c) as NSString).length, length: 0)
                } else if key == .enter {
                    text.replaceCharacters(in: selection, with: "\n")
                    selection = NSRange(location: selection.location + 1, length: 0)
                }
                continue
            }
            let effects = engine.handle(key, text: text, selection: selection)
            log += effects
            for effect in effects {
                switch effect {
                case .replace(let range, let string):
                    undoStack.append((text as String, selection))
                    text.replaceCharacters(in: range, with: string)
                case .select(let range, _): selection = range
                case .undo:
                    if let (old, sel) = undoStack.popLast() {
                        text.setString(old)
                        selection = NSRange(location: VimEngine.normalCaret(in: text, at: sel.location), length: 0)
                    }
                default: break
                }
            }
        }
        return self
    }

    /// テキストにカーソル位置を | で書き込んだもの
    var marked: String {
        let ns = NSMutableString(string: text)
        ns.insert("|", at: selection.location)
        return ns as String
    }
}

private func vim(_ start: String, _ keys: String) -> String { Buffer(start).keys(keys).marked }

@Test func vimMotions() {
    #expect(vim("|foo bar baz", "w") == "foo |bar baz")
    #expect(vim("|foo bar baz", "2w") == "foo bar |baz")
    #expect(vim("|foo.bar baz", "w") == "foo|.bar baz")
    #expect(vim("|foo.bar baz", "W") == "foo.bar |baz")
    #expect(vim("foo bar |baz", "b") == "foo |bar baz")
    #expect(vim("|foo bar", "e") == "fo|o bar")
    #expect(vim("|foo bar", "ee") == "foo ba|r")
    #expect(vim("foo |bar", "ge") == "fo|o bar")
    #expect(vim("  fo|o bar", "0") == "|  foo bar")
    #expect(vim("  fo|o bar", "^") == "  |foo bar")
    #expect(vim("|foo bar", "$") == "foo ba|r")
    #expect(vim("|abc\nde\nfghi", "jj") == "abc\nde\n|fghi")
    // 列を覚えておき、短い行を越えたら戻る
    #expect(vim("ab|cd\nx\nefgh", "jj") == "abcd\nx\nef|gh")
    #expect(vim("a\nb\n|c", "gg") == "|a\nb\nc")
    #expect(vim("|a\nb\n  c", "G") == "a\nb\n  |c")
    #expect(vim("|a\nb\nc", "2G") == "a\n|b\nc")
    #expect(vim("|f(a, b)", "fb") == "f(a, |b)")
    #expect(vim("|f(a, b)", "tb") == "f(a,| b)")
    #expect(vim("|a,b,c", "f,;") == "a,b|,c")
    #expect(vim("|a,b,c", "f,;,") == "a|,b,c")
    #expect(vim("|f(a, (b))", "%") == "f(a, (b)|)")
    #expect(vim("a\n\n|b\nc\n\nd", "}") == "a\n\nb\nc\n|\nd")
    #expect(vim("a\n\nb\n|c\n\nd", "{") == "a\n|\nb\nc\n\nd")
}

@Test func vimNormalCaretStaysOffTheNewline() {
    #expect(vim("|ab\n", "l") == "a|b\n")
    #expect(vim("|ab\n", "ll") == "a|b\n")
    #expect(vim("abc|\n", "") == "abc|\n")
    #expect(vim("|abcdef\nx", "$j") == "abcdef\n|x")
}

@Test func vimDeleteChangeYank() {
    #expect(vim("|foo bar baz", "dw") == "|bar baz")
    #expect(vim("foo |bar\nbaz", "dw") == "foo| \nbaz")
    #expect(vim("|foo bar baz", "d2w") == "|baz")
    #expect(vim("|foo bar baz", "2dw") == "|baz")
    #expect(vim("|one\ntwo\nthree", "dd") == "|two\nthree")
    #expect(vim("one\ntwo\n|three", "dd") == "one\n|two")
    #expect(vim("|one\ntwo\nthree", "2dd") == "|three")
    #expect(vim("|one\ntwo\nthree", "dj") == "|three")
    #expect(vim("foo b|ar", "D") == "foo |b")
    #expect(vim("f|oo", "x") == "f|o")
    #expect(vim("fo|o", "X") == "f|o")
    #expect(vim("|foo bar", "cwbaz<esc>") == "ba|z bar")
    #expect(vim("|a b", "cwx<esc>") == "|x b")
    #expect(vim("f(|a, b)", "ci(x<esc>") == "f(|x)")
    #expect(vim("f(|a, b)", "da(") == "|f")
    #expect(vim("say \"he|llo\" now", "ci\"bye<esc>") == "say \"by|e\" now")
    #expect(vim("foo b|ar baz", "diw") == "foo | baz")
    #expect(vim("foo b|ar baz", "daw") == "foo |baz")
    #expect(vim("    |let x = 1\nnext", "ccy<esc>") == "    |y\nnext")
    #expect(vim("|abc def", "yiwP") == "ab|cabc def")
    #expect(vim("|one\ntwo", "yyp") == "one\n|one\ntwo")
    #expect(vim("one\n|two", "yyp") == "one\ntwo\n|two")
    #expect(vim("|one\ntwo", "ddp") == "two\n|one")
    #expect(vim("|ab", "xp") == "b|a")
}

@Test func vimBlockObjectSelectsInnerLines() {
    let start = "if x {\n    f|oo()\n    bar()\n}\n"
    #expect(vim(start, "di{") == "if x {\n|}\n")
}

@Test func vimInsertCommands() {
    #expect(vim("f|oo", "ix<esc>") == "f|xoo")
    #expect(vim("f|oo", "ax<esc>") == "fo|xo")
    #expect(vim("  f|oo", "Ix<esc>") == "  |xfoo")
    #expect(vim("f|oo", "Ax<esc>") == "foo|x")
    #expect(vim("    f|oo", "obar<esc>") == "    foo\n    ba|r")
    #expect(vim("if x {|", "oy<esc>") == "if x {\n    |y")
    #expect(vim("    f|oo", "Obar<esc>") == "    ba|r\n    foo")
    #expect(vim("|x", "3ia<esc>") == "aa|ax")
}

@Test func vimRepeatUndoAndCounts() {
    #expect(vim("|a b c d", "dw.") == "|c d")
    #expect(vim("|a b c d", "dw2.") == "|d")
    #expect(vim("|foo foo", "cwbar<esc>w.") == "bar ba|r")
    #expect(vim("|x\ny", "Ahi<esc>j.") == "xhi\nyh|i")
    #expect(vim("|one two", "dwu") == "|one two")
    #expect(vim("|abc", "~~") == "AB|c")
    #expect(vim("|abc", "rx") == "|xbc")
    #expect(vim("|abc", "2rx") == "x|xc")
    #expect(vim("|a\n  b\nc", "J") == "a| b\nc")
    #expect(vim("|a\nb\nc", "3J") == "a b| c")
    #expect(vim("|a", ">>") == "    |a")
    #expect(vim("    |a", "<<") == "|a")
    #expect(vim("|abc", "gUiw") == "|ABC")
}

@Test func vimVisualMode() {
    #expect(vim("|foo bar", "vey") == "|foo bar")
    #expect(vim("|foo bar", "ved") == "| bar")
    #expect(vim("|a\nb\nc", "Vjd") == "|c")
    #expect(vim("|a\nb\nc", "Vj>") == "    |a\n    b\nc")
    #expect(vim("|foo bar", "veU") == "|FOO bar")
    #expect(vim("x |foo bar", "viwc<esc>") == "x|  bar")
    let buffer = Buffer("|foo bar")
    buffer.keys("vl")
    #expect(buffer.engine.mode == .visual)
    #expect(buffer.selection == NSRange(location: 0, length: 2))
    buffer.keys("<esc>")
    #expect(buffer.engine.mode == .normal)
    #expect(buffer.marked == "f|oo bar")
}

@Test func vimVisualPasteSwapsTheRegister() {
    let buffer = Buffer("|one two")
    buffer.keys("yiwwviwp")
    #expect(buffer.text as String == "one one")
    #expect(buffer.engine.register.text == "two")
}

@Test func vimSearchAndCommandLine() {
    #expect(vim("|a foo b foo", "/foo<cr>") == "a |foo b foo")
    #expect(vim("|a foo b foo", "/foo<cr>n") == "a foo b |foo")
    #expect(vim("|a foo b foo", "/foo<cr>nn") == "a |foo b foo")
    #expect(vim("a foo b |foo", "?foo<cr>") == "a |foo b foo")
    #expect(vim("|foo x foo", "*") == "foo x |foo")
    #expect(vim("|Foo foo", "/foo<cr>") == "Foo |foo")
    #expect(vim("|a\nb\nc", ":3<cr>") == "a\nb\n|c")
    #expect(vim("|a1 a2\na3", ":%s/a/b/g<cr>") == "b1 b2\n|b3")
    #expect(vim("|a1 a2\na3", ":s/a/b/<cr>") == "|b1 a2\na3")
    #expect(vim("|foo bar", ":s/(\\w+) (\\w+)/\\2 \\1/<cr>") == "|bar foo")
    #expect(vim("|x\ny\nz", "Vj:s/$/;/<cr>") == "x;\n|y;\nz")
    #expect(vim("|ab", "dfb") == "|")
}

@Test func vimCommandLineEffects() {
    let buffer = Buffer("|a")
    buffer.keys(":wq<cr>")
    #expect(buffer.log.contains(.saveAndClose))
    buffer.keys(":q!<cr>")
    #expect(buffer.log.contains(.close(force: true)))
    buffer.keys(":w<cr>")
    #expect(buffer.log.contains(.save))
    buffer.keys(":bogus<cr>")
    #expect(buffer.log.contains(.beep))
    #expect(buffer.engine.commandLine == nil)
    buffer.keys(":w")
    #expect(buffer.engine.pendingDisplay == ":w")
    buffer.keys("<esc>")
    #expect(buffer.engine.pendingDisplay == "")
}

@Test func vimPendingKeysAreShown() {
    let buffer = Buffer("|a b")
    buffer.keys("2d")
    #expect(buffer.engine.pendingDisplay == "2d")
    buffer.keys("<esc>")
    #expect(buffer.engine.pendingDisplay == "")
    #expect(buffer.marked == "|a b")
}

@Test func vimYankReportsTheRegister() {
    let buffer = Buffer("|one\ntwo")
    buffer.keys("yy")
    #expect(buffer.log.contains(.yank("one\n", linewise: true)))
}

@Test func vimReplacementTemplate() {
    #expect(VimEngine.template("\\1-&") == "$1-$0")
    #expect(VimEngine.template("$5") == "\\$5")
    #expect(VimEngine.template("a\\&b") == "a&b")
}
