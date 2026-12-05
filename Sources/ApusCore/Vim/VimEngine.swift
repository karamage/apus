import Foundation

public enum VimMode: Sendable, Equatable {
    case normal, insert, visual, visualLine
}

public enum VimKey: Hashable, Sendable {
    case char(Character)
    case ctrl(Character)
    case escape, enter, backspace
}

public struct VimRegister: Equatable, Sendable {
    public var text: String
    public var linewise: Bool
    public init(text: String, linewise: Bool) {
        self.text = text
        self.linewise = linewise
    }
}

public enum VimScroll: Sendable, Equatable { case center, top, bottom }

/// エンジンが返す、テキストビューにしてほしいこと。順番どおりに適用する
public enum VimEffect: Equatable, Sendable {
    /// 範囲を置き換える。位置はそれまでの置き換えを適用した後のテキストに対するもの
    case replace(NSRange, String)
    /// 選択（ノーマルモードでは長さ 0 のカーソル）。head はスクロールで見せる位置
    case select(NSRange, head: Int)
    case undo(Int), redo(Int)
    /// レジスタが変わった。アプリ側でクリップボードに写す
    case yank(String, linewise: Bool)
    case save, close(force: Bool), saveAndClose
    case scroll(VimScroll)
    case beep
    case message(String)
}

/// Vim のキー操作を解釈する。AppKit には触らず、テキストと選択を受け取って VimEffect の列を返す。
/// 挿入モード中の打鍵はテキストビューがそのまま処理し、エンジンには Esc だけが届く
public final class VimEngine {
    public private(set) var mode: VimMode = .normal
    public var register = VimRegister(text: "", linewise: false)
    /// : / ? で入力中のコマンドライン
    public private(set) var commandLine: String?
    /// ⌃D ⌃U ⌃F ⌃B で動く行数の基準（画面に見えている行数）
    public var pageLines = 40

    private var buf = NSMutableString()
    private var caret = 0
    private var anchor = 0
    private var head = 0
    private var effects: [VimEffect] = []
    private var keys: [VimKey] = []
    private var changed = false
    private var preferredColumn: Int?
    private var lastFind: (char: unichar, forward: Bool, till: Bool)?
    private var lastSearch: Search?
    private var lastVisualSelection: NSRange?
    private var exVisualLines: NSRange?
    // . の繰り返し
    private var lastChange: [VimKey] = []
    private var lastInsert: String?
    private var pendingChange: [VimKey]?
    private var replaying = false
    // 挿入モードに入ったときの状態。Esc で打たれた文字を取り出す
    private var insertStart = 0
    private var insertLengthBefore = 0
    private var insertCount = 1

    public init() {}

    /// 入力途中のキー（例 "2d"）か、入力中のコマンドライン
    public var pendingDisplay: String {
        if let commandLine { return commandLine }
        return keys.map { key in
            switch key {
            case .char(let c): return String(c)
            case .ctrl(let c): return "^" + c.uppercased()
            default: return ""
            }
        }.joined()
    }

    /// ファイルを切り替えたときなど。レジスタと直前の検索は残す
    public func reset(to mode: VimMode = .normal) {
        self.mode = mode
        keys = []
        commandLine = nil
        lastVisualSelection = nil
        pendingChange = nil
        preferredColumn = nil
    }

    /// 挿入モードのまま外から入った扱いにする（Vim を有効にした直後の Esc などのため）
    public func beginInsert(text: NSString, at location: Int) {
        mode = .insert
        insertStart = location
        insertLengthBefore = text.length
        insertCount = 1
        pendingChange = nil
    }

    /// マウスで選択したとき。長さがあればビジュアルモードへ。ノーマルモードで置き直すべき位置を返す
    public func userSelected(_ selection: NSRange, text: NSString) -> NSRange? {
        keys = []
        guard mode != .insert else { return nil }
        let t = VimText(text)
        if selection.length > 0 {
            if mode == .normal { mode = .visual }
            anchor = selection.location
            head = t.previousChar(NSMaxRange(selection))
            lastVisualSelection = selection
            return nil
        }
        mode = .normal
        let c = t.clampNormal(selection.location)
        return c == selection.location ? nil : NSRange(location: c, length: 0)
    }

    public static func normalCaret(in text: NSString, at location: Int) -> Int {
        VimText(text).clampNormal(location)
    }

    public func handle(_ key: VimKey, text: NSString, selection: NSRange) -> [VimEffect] {
        buf = NSMutableString(string: text)
        effects = []
        changed = false
        sync(selection)
        if mode == .insert {
            if key == .escape { leaveInsert(inserted: capturedInsert()) }
            emitCursor()
        } else if commandLine != nil {
            commandKey(key)
        } else {
            feed(key)
        }
        return effects
    }

    // MARK: 状態の同期

    private func sync(_ selection: NSRange) {
        let length = buf.length
        let location = min(selection.location, length)
        switch mode {
        case .insert:
            caret = location
        case .normal:
            if selection.length > 0, keys.isEmpty {
                _ = userSelected(selection, text: buf)
            } else {
                caret = location
            }
        case .visual, .visualLine:
            if selection != lastVisualSelection {
                if selection.length > 0 {
                    _ = userSelected(selection, text: buf)
                } else {
                    mode = .normal
                    caret = location
                    keys = []
                }
            }
        }
    }

    private var t: VimText { VimText(buf) }

    private func replace(_ range: NSRange, _ string: String) {
        if range.length == 0 && string.isEmpty { return }
        buf.replaceCharacters(in: range, with: string)
        effects.append(.replace(range, string))
        changed = true
    }

    private func substring(_ range: NSRange) -> String { buf.substring(with: range) }

    private func setRegister(_ text: String, linewise: Bool) {
        var text = text
        if linewise, !text.hasSuffix("\n") { text += "\n" }
        register = VimRegister(text: text, linewise: linewise)
        effects.append(.yank(text, linewise: linewise))
    }

    private func beep() { effects.append(.beep) }

    private func visualRange() -> NSRange {
        let text = t
        let lo = min(anchor, head)
        let hi = max(anchor, head)
        if mode == .visualLine {
            let a = text.lineStart(lo)
            return NSRange(location: a, length: NSMaxRange(text.lineRange(hi)) - a)
        }
        let end = min(text.length, text.nextChar(hi))
        return NSRange(location: lo, length: max(0, end - lo))
    }

    private func emitCursor() {
        switch mode {
        case .normal:
            caret = t.clampNormal(caret)
            effects.append(.select(NSRange(location: caret, length: 0), head: caret))
            lastVisualSelection = nil
        case .insert:
            effects.append(.select(NSRange(location: caret, length: 0), head: caret))
        case .visual, .visualLine:
            let range = visualRange()
            lastVisualSelection = range
            effects.append(.select(range, head: head))
        }
    }

    // MARK: キー列の解釈

    private struct Motion {
        var name: String
        var arg: Character?
        init(_ name: String, _ arg: Character? = nil) {
            self.name = name
            self.arg = arg
        }
    }

    private enum Target {
        case motion(Motion)
        case object(around: Bool, Character)
        case line
    }

    private enum Command {
        case move(Motion)
        case op(String, Target)
        case simple(String, Character?)
        case object(around: Bool, Character)
    }

    private enum Parse {
        case incomplete, invalid
        case complete(Int?, Command)
    }

    private enum MotionParse {
        case incomplete, invalid
        case motion(Motion)
    }

    private static let singleMotions = Set("hjklwbeWBE0^$G{}%;,nN+-_")
    private static let normalSimple = Set("xXDCsSYpPJu.~iaIAoOvV*#:/?")
    private static let visualSimple = Set("dxXDyYcsCS<>~uUJpPoOvV:/?")

    private func parseCount(_ k: [VimKey], _ i: inout Int) -> Int? {
        var n = 0
        var has = false
        while i < k.count, case .char(let c) = k[i], c.isASCII, let d = c.wholeNumberValue, d > 0 || has {
            n = min(n * 10 + d, 99_999)
            has = true
            i += 1
        }
        return has ? n : nil
    }

    private func parseMotion(_ k: [VimKey], _ i: inout Int) -> MotionParse {
        guard i < k.count else { return .incomplete }
        let key = k[i]
        i += 1
        switch key {
        case .enter: return .motion(Motion("+"))
        case .backspace: return .motion(Motion("h"))
        case .char(" "): return .motion(Motion("l"))
        case .char(let c) where Self.singleMotions.contains(c): return .motion(Motion(String(c)))
        case .char(let c) where "fFtT".contains(c):
            guard i < k.count else { return .incomplete }
            guard case .char(let a) = k[i] else { return .invalid }
            i += 1
            return .motion(Motion(String(c), a))
        case .char("g"):
            guard i < k.count else { return .incomplete }
            guard case .char(let c2) = k[i], "geE".contains(c2) else { return .invalid }
            i += 1
            return .motion(Motion("g" + String(c2)))
        default:
            return .invalid
        }
    }

    private func parseNormal(_ k: [VimKey]) -> Parse {
        var i = 0
        let count = parseCount(k, &i)
        guard i < k.count else { return .incomplete }
        switch k[i] {
        case .escape: return .invalid
        case .ctrl(let c):
            return "rdufb".contains(c) ? .complete(count, .simple("^" + String(c), nil)) : .invalid
        case .char(let c):
            if c == "g" {
                guard i + 1 < k.count else { return .incomplete }
                if case .char(let c2) = k[i + 1], "~uU".contains(c2) {
                    return parseOperator("g" + String(c2), count, k, i + 2)
                }
            }
            if "dcy<>".contains(c) { return parseOperator(String(c), count, k, i + 1) }
            if c == "z" {
                guard i + 1 < k.count else { return .incomplete }
                guard case .char(let c2) = k[i + 1], "ztb".contains(c2) else { return .invalid }
                return .complete(count, .simple("z" + String(c2), nil))
            }
            if c == "r" {
                guard i + 1 < k.count else { return .incomplete }
                guard case .char(let a) = k[i + 1] else { return .invalid }
                return .complete(count, .simple("r", a))
            }
            var j = i
            switch parseMotion(k, &j) {
            case .motion(let m): return .complete(count, .move(m))
            case .incomplete: return .incomplete
            case .invalid: break
            }
            return Self.normalSimple.contains(c) ? .complete(count, .simple(String(c), nil)) : .invalid
        default:
            var j = i
            if case .motion(let m) = parseMotion(k, &j) { return .complete(count, .move(m)) }
            return .invalid
        }
    }

    private func parseOperator(_ op: String, _ count: Int?, _ k: [VimKey], _ start: Int) -> Parse {
        var i = start
        let count2 = parseCount(k, &i)
        let total: Int? = count == nil && count2 == nil ? nil : (count ?? 1) * (count2 ?? 1)
        guard i < k.count else { return .incomplete }
        let last = op.last!
        if case .char(let c) = k[i] {
            if c == last { return .complete(total, .op(op, .line)) }
            if op.hasPrefix("g"), c == "g" {
                guard i + 1 < k.count else { return .incomplete }
                if case .char(let c2) = k[i + 1], c2 == last { return .complete(total, .op(op, .line)) }
            }
            if c == "i" || c == "a" {
                guard i + 1 < k.count else { return .incomplete }
                guard case .char(let o) = k[i + 1] else { return .invalid }
                return .complete(total, .op(op, .object(around: c == "a", o)))
            }
        }
        switch parseMotion(k, &i) {
        case .motion(let m): return .complete(total, .op(op, .motion(m)))
        case .incomplete: return .incomplete
        case .invalid: return .invalid
        }
    }

    private func parseVisual(_ k: [VimKey]) -> Parse {
        var i = 0
        let count = parseCount(k, &i)
        guard i < k.count else { return .incomplete }
        switch k[i] {
        case .escape: return .complete(count, .simple("esc", nil))
        case .ctrl(let c):
            return "dufb".contains(c) ? .complete(count, .simple("^" + String(c), nil)) : .invalid
        case .char(let c):
            if c == "i" || c == "a" {
                guard i + 1 < k.count else { return .incomplete }
                guard case .char(let o) = k[i + 1] else { return .invalid }
                return .complete(count, .object(around: c == "a", o))
            }
            if c == "r" {
                guard i + 1 < k.count else { return .incomplete }
                guard case .char(let a) = k[i + 1] else { return .invalid }
                return .complete(count, .simple("r", a))
            }
            var j = i
            switch parseMotion(k, &j) {
            case .motion(let m): return .complete(count, .move(m))
            case .incomplete: return .incomplete
            case .invalid: break
            }
            return Self.visualSimple.contains(c) ? .complete(count, .simple(String(c), nil)) : .invalid
        default:
            var j = i
            if case .motion(let m) = parseMotion(k, &j) { return .complete(count, .move(m)) }
            return .invalid
        }
    }

    private func feed(_ key: VimKey) {
        keys.append(key)
        let startedIn = mode
        let result = mode == .normal ? parseNormal(keys) : parseVisual(keys)
        switch result {
        case .incomplete:
            return
        case .invalid:
            if key != .escape { beep() }
            keys = []
            emitCursor()
        case .complete(let count, let command):
            let recorded = keys
            keys = []
            execute(count, command)
            if startedIn == .normal, !replaying {
                if mode == .insert {
                    pendingChange = recorded
                } else if changed {
                    lastChange = recorded
                    lastInsert = nil
                }
            }
            emitCursor()
        }
    }

    private func execute(_ count: Int?, _ command: Command) {
        switch command {
        case .move(let m): move(m, count: count)
        case .op(let op, let target): operate(op, target, count: count)
        case .simple(let name, let arg):
            if mode == .normal { normalCommand(name, arg, count: count) } else { visualCommand(name, arg, count: count) }
        case .object(let around, let o):
            guard let range = textObject(around: around, o, at: head), range.length > 0 else { return beep() }
            anchor = range.location
            head = t.previousChar(NSMaxRange(range))
        }
    }

    // MARK: 移動

    private enum Kind { case exclusive, inclusive, linewise }

    private func target(_ m: Motion, count: Int?, from p: Int) -> (Int, Kind)? {
        let n = count ?? 1
        let text = t
        switch m.name {
        case "h":
            let start = text.lineStart(p)
            guard p > start else { return nil }
            var q = p
            for _ in 0..<n where q > start { q = text.previousChar(q) }
            return (q, .exclusive)
        case "l":
            let end = text.lineEnd(p)
            guard p < end else { return nil }
            var q = p
            for _ in 0..<n where q < end { q = text.nextChar(q) }
            return (q, .exclusive)
        case "j", "k":
            var line = text.lineStart(p)
            var moved = 0
            for _ in 0..<n {
                guard let next = m.name == "j" ? text.nextLineStart(line) : text.previousLineStart(line) else { break }
                line = next
                moved += 1
            }
            guard moved > 0 else { return nil }
            let column = preferredColumn ?? (p - text.lineStart(p))
            preferredColumn = column
            return (line + min(column, text.lineEnd(line) - line), .linewise)
        case "+", "-", "_":
            var line = text.lineStart(p)
            let steps = m.name == "_" ? n - 1 : n
            for _ in 0..<steps {
                guard let next = m.name == "-" ? text.previousLineStart(line) : text.nextLineStart(line) else {
                    if m.name == "_" { break }
                    return nil
                }
                line = next
            }
            return (text.firstNonBlank(line), .linewise)
        case "w", "W", "b", "B", "e", "E", "ge", "gE":
            let big = m.name.last!.isUppercase
            var q = p
            for _ in 0..<n {
                switch m.name.lowercased() {
                case "w": q = text.wordForward(q, big: big)
                case "b": q = text.wordBackward(q, big: big)
                case "e": q = text.wordEnd(q, big: big)
                default: q = endOfPreviousWord(text, q, big: big)
                }
            }
            return (q, m.name.lowercased() == "e" || m.name.hasPrefix("g") ? .inclusive : .exclusive)
        case "0": return (text.lineStart(p), .exclusive)
        case "^": return (text.firstNonBlank(p), .exclusive)
        case "$":
            var line = text.lineStart(p)
            for _ in 0..<(n - 1) {
                guard let next = text.nextLineStart(line) else { break }
                line = next
            }
            preferredColumn = Int.max
            return (text.lineEnd(line), .exclusive)
        case "G", "gg":
            let line = count.map { $0 - 1 } ?? (m.name == "G" ? Int.max : 0)
            let start = line == Int.max ? text.clampNormal(text.length) : text.startOfLine(number: line)
            return (text.firstNonBlank(text.lineStart(start)), .linewise)
        case "{":
            var q = p
            for _ in 0..<n { q = text.paragraphBackward(q) }
            return (q, .exclusive)
        case "}":
            var q = p
            for _ in 0..<n { q = text.paragraphForward(q) }
            return (q, .exclusive)
        case "%":
            return text.matchBracket(p).map { ($0, .inclusive) }
        case "f", "F", "t", "T":
            guard let arg = m.arg, let c = unit(arg) else { return nil }
            let forward = m.name == "f" || m.name == "t"
            let till = m.name == "t" || m.name == "T"
            lastFind = (c, forward, till)
            return text.find(c, from: p, forward: forward, till: till, count: n, repeating: false)
                .map { ($0, forward ? .inclusive : .exclusive) }
        case ";", ",":
            guard let last = lastFind else { return nil }
            let forward = m.name == ";" ? last.forward : !last.forward
            return text.find(last.char, from: p, forward: forward, till: last.till, count: n, repeating: true)
                .map { ($0, forward ? .inclusive : .exclusive) }
        case "n", "N":
            guard var search = lastSearch else {
                effects.append(.message(L("No previous search")))
                return nil
            }
            if m.name == "N" { search.forward.toggle() }
            guard let q = find(search, from: p, count: n) else {
                effects.append(.message(L("Pattern not found: {0}", search.display)))
                return nil
            }
            return (q, .exclusive)
        default:
            return nil
        }
    }

    private func endOfPreviousWord(_ text: VimText, _ p: Int, big: Bool) -> Int {
        var i = p
        let c = text.cls(i, big: big)
        if c != 0 { while i > 0, text.cls(i - 1, big: big) == c { i -= 1 } }
        i -= 1
        while i > 0, text.cls(i, big: big) == 0 { i -= 1 }
        return max(0, i)
    }

    private func unit(_ c: Character) -> unichar? {
        let units = Array(String(c).utf16)
        return units.count == 1 ? units[0] : nil
    }

    private func move(_ m: Motion, count: Int?) {
        let keepsColumn = m.name == "j" || m.name == "k"
        if !keepsColumn { preferredColumn = nil }
        let from = mode == .normal ? caret : head
        guard let (q, _) = target(m, count: count, from: from) else { return beep() }
        if !keepsColumn, m.name != "$" { preferredColumn = nil }
        if mode == .normal {
            caret = q
        } else {
            head = min(q, max(0, buf.length - 1))
        }
    }

    // MARK: オペレータ

    private func operate(_ op: String, _ target: Target, count: Int?) {
        let text = t
        var range: NSRange
        var linewise = false
        switch target {
        case .line:
            let start = text.lineStart(caret)
            var last = start
            for _ in 0..<((count ?? 1) - 1) {
                guard let next = text.nextLineStart(last) else { break }
                last = next
            }
            range = NSRange(location: start, length: NSMaxRange(text.lineRange(last)) - start)
            linewise = true
        case .object(let around, let o):
            guard let r = textObject(around: around, o, at: caret) else { return beep() }
            range = r
        case .motion(let m):
            preferredColumn = nil
            if op == "c", m.name.lowercased() == "w", text.cls(caret, big: false) != 0 {
                // cw は語末までを変える（後ろの空白は残す）
                let big = m.name == "W"
                var q = caret
                for k in 0..<(count ?? 1) {
                    if k == 0, text.cls(q + 1, big: big) != text.cls(q, big: big) { continue }
                    q = text.wordEnd(q, big: big)
                }
                range = NSRange(location: caret, length: text.nextChar(q) - caret)
            } else {
                guard let (q, kind) = self.target(m, count: count, from: caret) else { return beep() }
                preferredColumn = nil
                let lo = min(caret, q)
                var hi = max(caret, q)
                switch kind {
                case .linewise:
                    let a = text.lineStart(lo)
                    range = NSRange(location: a, length: NSMaxRange(text.lineRange(hi)) - a)
                    linewise = true
                case .inclusive:
                    range = NSRange(location: lo, length: min(text.length, text.nextChar(hi)) - lo)
                case .exclusive:
                    if hi > lo, hi < text.length || text.isNewline(hi - 1), hi == text.lineStart(hi), text.lineStart(lo) != hi {
                        // 次の行の頭で終わる移動は、前の行の終わりまでにする
                        if m.name.lowercased() != "w", lo <= text.firstNonBlank(lo) {
                            let a = text.lineStart(lo)
                            range = NSRange(location: a, length: hi - a)
                            linewise = true
                            break
                        }
                        hi -= 1
                    }
                    range = NSRange(location: lo, length: hi - lo)
                }
            }
        }
        if range.length == 0, op != "c" { return }
        apply(op, range, linewise: linewise, count: 1)
    }

    private func apply(_ op: String, _ range: NSRange, linewise: Bool, count: Int) {
        let text = t
        switch op {
        case "d":
            var r = range
            let deleted = substring(r)
            if linewise, !deleted.hasSuffix("\n"), r.location > 0 {
                // 改行のない最後の行は、手前の改行ごと消す
                r = NSRange(location: r.location - 1, length: r.length + 1)
            }
            setRegister(deleted, linewise: linewise)
            replace(r, "")
            caret = linewise ? t.firstNonBlank(t.clampNormal(r.location)) : r.location
        case "y":
            setRegister(substring(range), linewise: linewise)
            if !linewise || range.location < text.lineStart(caret) { caret = range.location }
        case "c":
            if linewise {
                let indent = text.indent(range.location)
                var r = range
                let old = substring(range)
                if old.hasSuffix("\n") { r.length -= 1 }
                setRegister(old, linewise: true)
                replace(r, indent)
                enterInsert(at: r.location + (indent as NSString).length)
            } else {
                if range.length > 0 { setRegister(substring(range), linewise: false) }
                replace(range, "")
                enterInsert(at: range.location)
            }
        case ">", "<":
            shiftLines(range, by: op == ">" ? count : -count)
            caret = t.firstNonBlank(range.location)
        case "g~", "gu", "gU":
            let old = substring(range)
            let new: String
            switch op {
            case "gu": new = old.lowercased()
            case "gU": new = old.uppercased()
            default: new = String(old.map { $0.isUppercase ? Character($0.lowercased()) : Character($0.uppercased()) })
            }
            if new != old { replace(range, new) }
            caret = range.location
        default:
            break
        }
    }

    private func shiftLines(_ range: NSRange, by levels: Int) {
        let text = t
        let start = text.lineStart(range.location)
        let lastLine = text.lineStart(max(range.location, NSMaxRange(range) - 1))
        let end = text.lineEnd(lastLine)
        let block = substring(NSRange(location: start, length: end - start))
        let pad = String(repeating: " ", count: 4 * abs(levels))
        let shifted = block.components(separatedBy: "\n").map { line -> String in
            if levels > 0 { return line.isEmpty ? line : pad + line }
            var out = Substring(line)
            var removed = 0
            while removed < pad.count, out.first == " " {
                out = out.dropFirst()
                removed += 1
            }
            return String(out)
        }.joined(separator: "\n")
        if shifted != block { replace(NSRange(location: start, length: end - start), shifted) }
    }

    private func textObject(around: Bool, _ o: Character, at p: Int) -> NSRange? {
        let text = t
        switch o {
        case "w": return text.wordObject(p, around: around, big: false)
        case "W": return text.wordObject(p, around: around, big: true)
        case "\"", "'", "`": return unit(o).flatMap { text.quoteObject(p, quote: $0, around: around) }
        case "(", ")", "b": return text.bracketObject(p, open: 0x28, close: 0x29, around: around)
        case "[", "]": return text.bracketObject(p, open: 0x5B, close: 0x5D, around: around)
        case "{", "}", "B": return text.bracketObject(p, open: 0x7B, close: 0x7D, around: around)
        case "<", ">": return text.bracketObject(p, open: 0x3C, close: 0x3E, around: around)
        default: return nil
        }
    }

    // MARK: ノーマルモードのコマンド

    private func normalCommand(_ name: String, _ arg: Character?, count: Int?) {
        let n = count ?? 1
        let text = t
        switch name {
        case "x", "s":
            let end = text.lineEnd(caret)
            var q = caret
            for _ in 0..<n where q < end { q = text.nextChar(q) }
            if name == "s" {
                apply("c", NSRange(location: caret, length: q - caret), linewise: false, count: 1)
            } else if q > caret {
                apply("d", NSRange(location: caret, length: q - caret), linewise: false, count: 1)
            }
        case "X":
            let start = text.lineStart(caret)
            var q = caret
            for _ in 0..<n where q > start { q = text.previousChar(q) }
            guard q < caret else { return beep() }
            apply("d", NSRange(location: q, length: caret - q), linewise: false, count: 1)
        case "D", "C":
            let end = text.lineEnd(caret)
            apply(name == "D" ? "d" : "c", NSRange(location: caret, length: end - caret), linewise: false, count: 1)
        case "S": operate("c", .line, count: count)
        case "Y": operate("y", .line, count: count)
        case "p", "P": paste(before: name == "P", count: n)
        case "J": join(max(1, n - 1))
        case "u": effects.append(.undo(n))
        case "^r": effects.append(.redo(n))
        case ".": repeatLastChange(count: count)
        case "~":
            let end = text.lineEnd(caret)
            var q = caret
            for _ in 0..<n where q < end { q = text.nextChar(q) }
            guard q > caret else { return }
            apply("g~", NSRange(location: caret, length: q - caret), linewise: false, count: 1)
            caret = q
        case "r":
            guard let arg else { return }
            let end = text.lineEnd(caret)
            var q = caret
            var replaced = 0
            while replaced < n, q < end {
                q = text.nextChar(q)
                replaced += 1
            }
            guard replaced == n else { return beep() }
            let with = String(repeating: String(arg), count: n)
            replace(NSRange(location: caret, length: q - caret), with)
            caret += (with as NSString).length - (String(arg) as NSString).length
        case "i": enterInsert(at: caret, count: n)
        case "a": enterInsert(at: text.lineEnd(caret) == text.lineStart(caret) ? caret : text.nextChar(caret), count: n)
        case "I": enterInsert(at: text.firstNonBlank(caret), count: n)
        case "A": enterInsert(at: text.lineEnd(caret), count: n)
        case "o":
            let end = text.lineEnd(caret)
            let lineText = substring(NSRange(location: text.lineStart(caret), length: end - text.lineStart(caret)))
            let indent = text.indent(caret) + (lineText.trimmingCharacters(in: .whitespaces).hasSuffix("{") ? "    " : "")
            replace(NSRange(location: end, length: 0), "\n" + indent)
            enterInsert(at: end + 1 + (indent as NSString).length)
        case "O":
            let start = text.lineStart(caret)
            let indent = text.indent(caret)
            replace(NSRange(location: start, length: 0), indent + "\n")
            enterInsert(at: start + (indent as NSString).length)
        case "v", "V":
            guard buf.length > 0 else { return beep() }
            mode = name == "v" ? .visual : .visualLine
            anchor = caret
            head = caret
        case "*", "#":
            guard let word = text.wordObject(caret, around: false, big: false), text.cls(word.location, big: false) == 1 else {
                return beep()
            }
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: substring(word)) + "\\b"
            let search = Search(pattern: pattern, display: substring(word), forward: name == "*", ignoreCase: false)
            lastSearch = search
            if let q = find(search, from: word.location, count: n) { caret = q } else { beep() }
        case ":", "/", "?":
            commandLine = name
        case "zz": effects.append(.scroll(.center))
        case "zt": effects.append(.scroll(.top))
        case "zb": effects.append(.scroll(.bottom))
        case "^d", "^u", "^f", "^b":
            let lines = name == "^d" || name == "^u" ? max(1, pageLines / 2) : max(1, pageLines - 2)
            let down = name == "^d" || name == "^f"
            if let (q, _) = target(Motion(down ? "j" : "k"), count: lines * n, from: caret) {
                caret = q
                effects.append(.scroll(.center))
            } else {
                beep()
            }
        default:
            beep()
        }
    }

    private func paste(before: Bool, count: Int) {
        guard !register.text.isEmpty else { return beep() }
        let text = t
        let body = String(repeating: register.text, count: count)
        if register.linewise {
            var lines = body
            if !lines.hasSuffix("\n") { lines += "\n" }
            if before {
                let at = text.lineStart(caret)
                replace(NSRange(location: at, length: 0), lines)
                caret = t.firstNonBlank(at)
            } else if let next = text.nextLineStart(caret) {
                replace(NSRange(location: next, length: 0), lines)
                caret = t.firstNonBlank(next)
            } else {
                // 改行で終わっていない最後の行の下に貼る
                let at = text.length
                replace(NSRange(location: at, length: 0), "\n" + String(lines.dropLast()))
                caret = t.firstNonBlank(at + 1)
            }
        } else {
            let at = before || text.lineEnd(caret) == text.lineStart(caret) ? caret : text.nextChar(caret)
            replace(NSRange(location: at, length: 0), body)
            caret = at + max(0, (body as NSString).length - 1)
        }
    }

    private func join(_ times: Int) {
        for index in 0..<times {
            let text = t
            let end = text.lineEnd(caret)
            guard end < text.length else {
                if index == 0 { beep() }
                return
            }
            var next = end + 1
            while next < text.length, text.isBlank(text.char(next)) { next += 1 }
            let following = text.char(next)
            let lineEmpty = end == text.lineStart(end)
            let endsBlank = end > 0 && text.isBlank(text.char(end - 1))
            let separator = lineEmpty || endsBlank || next >= text.length || following == VimText.newline || following == 0x29
                ? "" : " "
            replace(NSRange(location: end, length: next - end), separator)
            caret = end
        }
    }

    // MARK: 挿入モード

    private func enterInsert(at location: Int, count: Int = 1) {
        mode = .insert
        caret = location
        insertStart = location
        insertLengthBefore = buf.length
        insertCount = count
    }

    /// 挿入モードで打たれた文字列。カーソルが入った位置より前に戻っていたり、途中で消していたら取れない
    private func capturedInsert() -> String? {
        let typed = caret - insertStart
        guard typed >= 0, buf.length - insertLengthBefore == typed else { return nil }
        return substring(NSRange(location: insertStart, length: typed))
    }

    private func leaveInsert(inserted: String?) {
        if let inserted, !inserted.isEmpty, insertCount > 1 {
            let extra = String(repeating: inserted, count: insertCount - 1)
            replace(NSRange(location: caret, length: 0), extra)
            caret += (extra as NSString).length
        }
        if !replaying, let pending = pendingChange {
            lastChange = pending
            lastInsert = inserted
        }
        pendingChange = nil
        mode = .normal
        let text = t
        if caret > text.lineStart(caret) { caret = text.previousChar(caret) }
    }

    private func repeatLastChange(count: Int?) {
        guard !lastChange.isEmpty else { return beep() }
        var replay = lastChange
        if let count {
            var i = 0
            _ = parseCount(replay, &i)
            replay = String(count).map { VimKey.char($0) } + replay[i...]
        }
        guard case .complete(let c, let command) = parseNormal(replay) else { return }
        replaying = true
        defer { replaying = false }
        execute(c, command)
        if mode == .insert {
            if let text = lastInsert, !text.isEmpty {
                replace(NSRange(location: caret, length: 0), text)
                caret += (text as NSString).length
            }
            leaveInsert(inserted: lastInsert)
        }
    }

    // MARK: ビジュアルモードのコマンド

    private func visualCommand(_ name: String, _ arg: Character?, count: Int?) {
        let n = count ?? 1
        let range = visualRange()
        let linewise = mode == .visualLine
        let text = t
        let lineRange: NSRange = {
            let a = text.lineStart(range.location)
            let b = NSMaxRange(text.lineRange(max(range.location, NSMaxRange(range) - 1)))
            return NSRange(location: a, length: b - a)
        }()
        switch name {
        case "esc":
            mode = .normal
            caret = head
        case "v", "V":
            let next: VimMode = name == "v" ? .visual : .visualLine
            if mode == next {
                mode = .normal
                caret = head
            } else {
                mode = next
            }
        case "o":
            swap(&anchor, &head)
        case "d", "x":
            mode = .normal
            apply("d", range, linewise: linewise, count: 1)
        case "X", "D":
            mode = .normal
            apply("d", lineRange, linewise: true, count: 1)
        case "y":
            mode = .normal
            apply("y", range, linewise: linewise, count: 1)
            caret = range.location
        case "Y":
            mode = .normal
            apply("y", lineRange, linewise: true, count: 1)
            caret = range.location
        case "c", "s":
            mode = .normal
            apply("c", range, linewise: linewise, count: 1)
        case "C", "S":
            mode = .normal
            apply("c", lineRange, linewise: true, count: 1)
        case ">", "<":
            mode = .normal
            apply(name, lineRange, linewise: true, count: n)
        case "~", "u", "U":
            mode = .normal
            apply(name == "~" ? "g~" : name == "u" ? "gu" : "gU", range, linewise: false, count: 1)
        case "J":
            mode = .normal
            caret = range.location
            let lines = substring(lineRange).filter { $0 == "\n" }.count
            join(max(1, lines - 1))
        case "p", "P":
            guard !register.text.isEmpty else { return beep() }
            mode = .normal
            let old = substring(range)
            var body = register.text
            if register.linewise, !linewise, body.hasSuffix("\n") { body = "\n" + body.dropLast() + "\n" }
            replace(range, body)
            setRegister(old, linewise: linewise)
            caret = range.location
        case "r":
            guard let arg else { return }
            mode = .normal
            let old = substring(range)
            let new = String(old.map { $0 == "\n" ? $0 : arg })
            if new != old { replace(range, new) }
            caret = range.location
        case ":":
            exVisualLines = lineRange
            mode = .normal
            caret = range.location
            commandLine = ":'<,'>"
        case "/", "?":
            commandLine = name
        case "^d", "^u", "^f", "^b":
            let lines = name == "^d" || name == "^u" ? max(1, pageLines / 2) : max(1, pageLines - 2)
            let down = name == "^d" || name == "^f"
            if let (q, _) = target(Motion(down ? "j" : "k"), count: lines * n, from: head) {
                head = q
                effects.append(.scroll(.center))
            }
        default:
            beep()
        }
    }

    // MARK: コマンドライン

    private func commandKey(_ key: VimKey) {
        guard var line = commandLine else { return }
        switch key {
        case .escape:
            commandLine = nil
            emitCursor()
        case .backspace:
            line.removeLast()
            commandLine = line.isEmpty ? nil : line
            if line.isEmpty { emitCursor() }
        case .enter:
            commandLine = nil
            run(line)
            emitCursor()
        case .char(let c):
            commandLine = line + String(c)
        case .ctrl("u"):
            commandLine = String(line.prefix(1))
        default:
            break
        }
    }

    private func run(_ line: String) {
        guard let kind = line.first else { return }
        let body = String(line.dropFirst())
        if kind == "/" || kind == "?" {
            let search: Search
            if body.isEmpty {
                guard let last = lastSearch else { return beep() }
                search = Search(pattern: last.pattern, display: last.display, forward: kind == "/", ignoreCase: last.ignoreCase)
            } else {
                search = Search(typed: body, forward: kind == "/")
            }
            lastSearch = search
            let from = mode == .normal ? caret : head
            guard let q = find(search, from: from, count: 1) else {
                effects.append(.message(L("Pattern not found: {0}", search.display)))
                return beep()
            }
            if mode == .normal { caret = q } else { head = q }
            return
        }
        ex(body.trimmingCharacters(in: .whitespaces))
    }

    private func ex(_ command: String) {
        var c = Substring(command)
        var lines: NSRange?
        let text = t
        if c.hasPrefix("'<,'>") {
            lines = exVisualLines
            c = c.dropFirst(5)
        } else if c.hasPrefix("%") {
            lines = NSRange(location: 0, length: text.length)
            c = c.dropFirst()
        }
        let name = String(c).trimmingCharacters(in: .whitespaces)
        if let number = Int(name) {
            caret = text.firstNonBlank(text.startOfLine(number: max(0, number - 1)))
            return
        }
        switch name {
        case "$": caret = text.firstNonBlank(text.clampNormal(text.length))
        case "w", "w!": effects.append(.save)
        case "q": effects.append(.close(force: false))
        case "q!": effects.append(.close(force: true))
        case "wq", "wq!", "x", "x!": effects.append(.saveAndClose)
        case "noh", "nohlsearch", "": break
        default:
            if name.hasPrefix("s"), let delimiter = name.dropFirst().first, !delimiter.isLetter, !delimiter.isNumber,
                !delimiter.isWhitespace
            {
                substitute(String(name.dropFirst()), lines: lines ?? text.lineRange(caret))
            } else {
                effects.append(.message(L("Not an editor command: {0}", command)))
                beep()
            }
        }
    }

    /// :s/pattern/replacement/flags。パターンは NSRegularExpression（ICU）の書き方。\< \> は \b として扱う
    private func substitute(_ spec: String, lines: NSRange) {
        guard let delimiter = spec.first else { return }
        var parts: [String] = [""]
        var escaped = false
        for ch in spec.dropFirst() {
            if escaped {
                if ch != delimiter { parts[parts.count - 1].append("\\") }
                parts[parts.count - 1].append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == delimiter {
                parts.append("")
            } else {
                parts[parts.count - 1].append(ch)
            }
        }
        if escaped { parts[parts.count - 1].append("\\") }
        var pattern = parts[0]
        let replacement = parts.count > 1 ? parts[1] : ""
        let flags = parts.count > 2 ? parts[2] : ""
        if pattern.isEmpty {
            guard let last = lastSearch else { return beep() }
            pattern = last.pattern
        } else {
            pattern = Search.convert(pattern)
        }
        let options: NSRegularExpression.Options = flags.contains("i") ? [.caseInsensitive] : []
        guard let regex = (try? NSRegularExpression(pattern: pattern, options: options))
            ?? (try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: parts[0]), options: options))
        else { return beep() }
        let template = Self.template(replacement)
        let global = flags.contains("g")

        var lines = lines
        // 行の範囲は末尾の改行を含む。その後ろの空の「行」は対象にしない
        if lines.length > 0, t.isNewline(NSMaxRange(lines) - 1) { lines.length -= 1 }
        let region = substring(lines)
        var rows = region.components(separatedBy: "\n")
        var total = 0
        var lastChangedRow: Int?
        for (index, row) in rows.enumerated() {
            let ns = row as NSString
            let all = regex.matches(in: row, range: NSRange(location: 0, length: ns.length))
            let matches = global ? all : Array(all.prefix(1))
            guard !matches.isEmpty else { continue }
            var result = ""
            var last = 0
            for match in matches {
                result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
                result += regex.replacementString(for: match, in: row, offset: 0, template: template)
                last = NSMaxRange(match.range)
            }
            result += ns.substring(from: last)
            rows[index] = result
            total += matches.count
            lastChangedRow = index
        }
        guard let lastChangedRow else {
            effects.append(.message(L("Pattern not found: {0}", parts[0])))
            return beep()
        }
        let updated = rows.joined(separator: "\n")
        if updated != region { replace(lines, updated) }
        let offset = rows[..<lastChangedRow].reduce(0) { $0 + ($1 as NSString).length + 1 }
        caret = t.firstNonBlank(lines.location + offset)
        if total > 1 { effects.append(.message(L("{0} substitutions", total))) }
    }

    /// Vim の置換文字列（\1 と &）を NSRegularExpression のテンプレート（$1 と $0）にする
    static func template(_ replacement: String) -> String {
        var out = ""
        var escaped = false
        for ch in replacement {
            if escaped {
                escaped = false
                if ch.isASCII, let d = ch.wholeNumberValue {
                    out += "$\(d)"
                } else if ch == "n" {
                    out += "\n"
                } else if ch == "t" {
                    out += "\t"
                } else {
                    out += NSRegularExpression.escapedTemplate(for: String(ch))
                }
            } else if ch == "\\" {
                escaped = true
            } else if ch == "&" {
                out += "$0"
            } else {
                out += NSRegularExpression.escapedTemplate(for: String(ch))
            }
        }
        if escaped { out += "\\\\" }
        return out
    }

    // MARK: 検索

    struct Search {
        var pattern: String
        var display: String
        var forward: Bool
        var ignoreCase: Bool

        init(pattern: String, display: String, forward: Bool, ignoreCase: Bool) {
            self.pattern = pattern
            self.display = display
            self.forward = forward
            self.ignoreCase = ignoreCase
        }

        /// / で打たれたパターン。大文字を含まなければ大小を区別しない（smartcase）。正規表現として読めなければ文字どおりに探す
        init(typed: String, forward: Bool) {
            let converted = Self.convert(typed)
            let ignoreCase = !typed.contains { $0.isUppercase }
            let valid = (try? NSRegularExpression(pattern: converted)) != nil
            self.init(
                pattern: valid ? converted : NSRegularExpression.escapedPattern(for: typed), display: typed,
                forward: forward, ignoreCase: ignoreCase)
        }

        static func convert(_ pattern: String) -> String {
            pattern.replacingOccurrences(of: "\\<", with: "\\b").replacingOccurrences(of: "\\>", with: "\\b")
        }

        var regex: NSRegularExpression? {
            try? NSRegularExpression(pattern: pattern, options: ignoreCase ? [.caseInsensitive] : [])
        }
    }

    private func find(_ search: Search, from p: Int, count: Int) -> Int? {
        guard let regex = search.regex else { return nil }
        let starts = regex.matches(in: buf as String, range: NSRange(location: 0, length: buf.length)).map(\.range.location)
        guard let first = starts.first, let last = starts.last else { return nil }
        var position = p
        for _ in 0..<count {
            // 端まで行ったら反対側から続ける
            position = search.forward ? (starts.first { $0 > position } ?? first) : (starts.last { $0 < position } ?? last)
        }
        return position
    }
}
