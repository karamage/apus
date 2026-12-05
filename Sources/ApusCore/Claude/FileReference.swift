import Foundation

/// チャット本文中の `TaskStore.swift:42` や `Sources/Apus/Editor/EditorView.swift` を拾って解決する
public struct FileReference: Sendable, Equatable {
    /// マッチした UTF-16 範囲
    public var range: NSRange
    /// プロジェクトルートからの相対パス
    public var path: String
    /// 0 始まりの行番号（指定が無ければ nil）
    public var line: Int?

    public init(range: NSRange, path: String, line: Int?) {
        self.range = range
        self.path = path
        self.line = line
    }
}

public enum FileReferenceParser {
    /// 文字列（インラインコードなど）がプロジェクト内のファイル参照なら解決して返す
    public static func resolve(_ token: String, files: [String]) -> (path: String, line: Int?)? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count < 260, !trimmed.contains(" ") else { return nil }

        // 末尾の :42 または :42:10 を切り出す
        var rawPath = trimmed
        var lineNumber: Int?
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count >= 2, let n = Int(parts[1]), n > 0 {
            rawPath = String(parts[0])
            lineNumber = n - 1
        }

        // 先頭の ./ や / を整える
        while rawPath.hasPrefix("./") { rawPath = String(rawPath.dropFirst(2)) }
        guard rawPath.contains(".") else { return nil }

        // 1. 相対パス完全一致
        if files.contains(rawPath) {
            return (rawPath, lineNumber)
        }
        // 2. パス末尾一致（例: Editor/EditorView.swift）
        let suffix = "/" + rawPath
        if let match = files.first(where: { $0.hasSuffix(suffix) }) {
            return (match, lineNumber)
        }
        // 3. ファイル名一致（一意または最初の一致）
        if !rawPath.contains("/"), let match = files.first(where: { ($0 as NSString).lastPathComponent == rawPath }) {
            return (match, lineNumber)
        }
        return nil
    }
}
