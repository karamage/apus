import AppKit
import ApusCore
import CoreServices

/// 開いている 1 ファイル。テキストは NSTextStorage のまま持ち、タブを切り替えても
/// 色分けもアンドゥ履歴も作り直さない
@MainActor
final class Document {
    let url: URL
    let storage = NSTextStorage()
    let undoManager = UndoManager()
    let highlighter: Highlighter?
    private(set) var savedText: String
    var isDirty: Bool { storage.string != savedText }
    var diagnostics: [Diagnostic] = []
    /// ビルドの出力から拾った問題。LSP の診断と重ねて表示する
    var buildIssues: [BuildIssue] = []
    /// HEAD にある内容。git の外のファイルや HEAD と比べられないときは nil
    var gitBase: String?
    /// HEAD と比べて変わった行（0 始まり）。ガターに印を出す
    private(set) var lineMarks: [Int: GitInfo.LineMark] = [:]
    var selection = NSRange(location: 0, length: 0)
    var scrollOrigin: NSPoint = .zero
    private(set) var lineStarts: [Int] = [0]
    /// Swift ファイルの宣言シンボル一覧（パンくず・⇧⌘O で使う）
    private var cachedSymbols: [SwiftSymbol]?

    var isSwift: Bool { url.pathExtension == "swift" }
    var name: String { url.lastPathComponent }

    var symbols: [SwiftSymbol] {
        guard isSwift else { return [] }
        if let cachedSymbols { return cachedSymbols }
        let parsed = SwiftSymbols.extract(from: storage.string)
        cachedSymbols = parsed
        return parsed
    }

    func enclosingSymbols(at location: Int) -> [SwiftSymbol] {
        guard isSwift else { return [] }
        return SwiftSymbols.enclosing(atLine: line(at: location), in: symbols)
    }

    func invalidateSymbols() { cachedSymbols = nil }

    init(url: URL, text: String) {
        self.url = url
        savedText = text
        highlighter = url.pathExtension == "swift" ? Highlighter() : nil
        storage.setAttributedString(NSAttributedString(string: text, attributes: Self.baseAttributes))
        highlighter?.attach(to: storage)
        recomputeLines()
    }

    static var baseAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.18
        return [.font: Theme.code, .foregroundColor: Theme.text, .paragraphStyle: paragraph, .ligature: 0]
    }

    func updateLineMarks() {
        guard let gitBase else {
            lineMarks = [:]
            return
        }
        lineMarks = GitInfo.lineMarks(base: gitBase, current: storage.string)
    }

    func recomputeLines() {
        cachedSymbols = nil
        let ns = storage.string as NSString
        var starts = [0]
        starts.reserveCapacity(ns.length / 30)
        let length = ns.length
        var index = 0
        let buffer = UnsafeMutablePointer<unichar>.allocate(capacity: 4096)
        defer { buffer.deallocate() }
        while index < length {
            let chunk = min(4096, length - index)
            ns.getCharacters(buffer, range: NSRange(location: index, length: chunk))
            for offset in 0..<chunk where buffer[offset] == 0x0A {
                starts.append(index + offset + 1)
            }
            index += chunk
        }
        lineStarts = starts
    }

    /// 0 始まりの行番号
    func line(at location: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= location { low = mid } else { high = mid - 1 }
        }
        return low
    }

    func position(at location: Int) -> LSPPosition {
        let line = line(at: location)
        return LSPPosition(line: line, character: location - lineStarts[line])
    }

    func location(of position: LSPPosition) -> Int {
        guard position.line < lineStarts.count else { return storage.length }
        let start = lineStarts[position.line]
        let end = position.line + 1 < lineStarts.count ? lineStarts[position.line + 1] - 1 : storage.length
        return min(start + position.character, max(start, end))
    }

    func range(of range: LSPRange) -> NSRange {
        let start = location(of: range.start)
        let end = max(start, location(of: range.end))
        return NSRange(location: start, length: end - start)
    }

    func save() throws {
        let text = storage.string
        try text.write(to: url, atomically: true, encoding: .utf8)
        savedText = text
    }

    /// 外部（主に Claude）がファイルを書き換えたとき。未保存の変更があれば上書きしない
    @discardableResult
    func reloadFromDisk() -> Bool {
        guard !isDirty, let text = try? String(contentsOf: url, encoding: .utf8), text != savedText else {
            return false
        }
        savedText = text
        // 全置換ではなく変わった区間だけ差し替える。カーソル位置とスクロールが飛ばない
        let old = storage.string as NSString
        let new = text as NSString
        var prefix = 0
        let limit = min(old.length, new.length)
        while prefix < limit, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix,
            old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix)
        {
            suffix += 1
        }
        let replaced = NSRange(location: prefix, length: old.length - prefix - suffix)
        let replacement = new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix))
        storage.beginEditing()
        storage.replaceCharacters(in: replaced, with: NSAttributedString(string: replacement, attributes: Self.baseAttributes))
        storage.endEditing()
        undoManager.removeAllActions()
        recomputeLines()
        return true
    }
}
