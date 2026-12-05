import Foundation

public struct LSPPosition: Sendable, Equatable, Hashable {
    public var line: Int
    /// UTF-16 単位
    public var character: Int
    public init(line: Int, character: Int) {
        self.line = line
        self.character = character
    }
    var json: JSON { ["line": .number(Double(line)), "character": .number(Double(character))] }
    init?(_ json: JSON?) {
        guard let line = json?["line"]?.int, let character = json?["character"]?.int else { return nil }
        self.line = line
        self.character = character
    }
}

public struct LSPRange: Sendable, Equatable, Hashable {
    public var start: LSPPosition
    public var end: LSPPosition
    init?(_ json: JSON?) {
        guard let start = LSPPosition(json?["start"]), let end = LSPPosition(json?["end"]) else { return nil }
        self.start = start
        self.end = end
    }
    public init(start: LSPPosition, end: LSPPosition) {
        self.start = start
        self.end = end
    }
}

public enum DiagnosticSeverity: Int, Sendable, Comparable {
    case error = 1, warning, information, hint
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct Diagnostic: Sendable, Equatable, Hashable {
    public var range: LSPRange
    public var severity: DiagnosticSeverity
    public var message: String
    public var source: String

    public init(range: LSPRange, severity: DiagnosticSeverity, message: String, source: String) {
        self.range = range
        self.severity = severity
        self.message = message
        self.source = source
    }
}

public struct CompletionItem: Sendable, Equatable {
    public enum Kind: Int, Sendable {
        case text = 1, method, function, constructor, field, variable, `class`, interface, module, property,
            unit, value, `enum`, keyword, snippet, color, file, reference, folder, enumMember, constant,
            `struct`, event, `operator`, typeParameter
    }
    public var label: String
    public var detail: String
    public var kind: Kind
    /// プレースホルダを外した、実際に挿入する文字列
    public var insertText: String
    /// 挿入後のカーソル位置（insertText 内の UTF-16 オフセット）。最初のプレースホルダの位置
    public var cursorOffset: Int?
    /// Tab で移動できるプレースホルダの範囲一覧（insertText 内の UTF-16 範囲）
    public var placeholders: [Range<Int>]
    public var replaceRange: LSPRange?
    public var filterText: String
    public var sortText: String
}

public struct Location: Sendable, Equatable {
    public var uri: URL
    public var range: LSPRange

    public init(uri: URL, range: LSPRange) {
        self.uri = uri
        self.range = range
    }
}

public struct TextEdit: Sendable, Equatable {
    public var range: LSPRange
    public var newText: String

    public init(range: LSPRange, newText: String) {
        self.range = range
        self.newText = newText
    }
}

public struct WorkspaceEdit: Sendable, Equatable {
    public var changes: [URL: [TextEdit]]

    public init(changes: [URL: [TextEdit]]) {
        self.changes = changes
    }
}

extension CompletionItem {
    init?(_ json: JSON) {
        guard let label = json["label"]?.string else { return nil }
        self.label = label
        detail = json["detail"]?.string ?? ""
        kind = Kind(rawValue: json["kind"]?.int ?? 1) ?? .text
        filterText = json["filterText"]?.string ?? label
        sortText = json["sortText"]?.string ?? label
        var text = json["textEdit"]?["newText"]?.string ?? json["insertText"]?.string ?? label
        replaceRange = LSPRange(json["textEdit"]?["range"]) ?? LSPRange(json["textEdit"]?["replace"])
        cursorOffset = nil
        placeholders = []
        if json["insertTextFormat"]?.int == 2 {
            let expanded = Snippet.expandDetailed(text)
            text = expanded.text
            cursorOffset = expanded.cursor
            placeholders = expanded.placeholders
        }
        insertText = text
    }
}
