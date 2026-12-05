import Foundation

/// プロジェクト横断テキスト検索のオプション
public struct SearchOptions: Sendable, Equatable {
    public var caseSensitive: Bool
    public var useRegex: Bool
    public var fileFilter: String

    public init(caseSensitive: Bool = false, useRegex: Bool = false, fileFilter: String = "") {
        self.caseSensitive = caseSensitive
        self.useRegex = useRegex
        self.fileFilter = fileFilter
    }
}

/// 検索の 1 件の一致
public struct SearchMatch: Sendable, Equatable {
    /// プロジェクトルートからの相対パス
    public var path: String
    /// 0 始まりの行番号
    public var line: Int
    /// 行頭からの UTF-16 列位置
    public var column: Int
    /// 一致した文字列の UTF-16 長さ
    public var length: Int
    /// 表示用の行テキスト（先頭空白を落としたもの）
    public var preview: String
    /// preview 内での一致開始位置（UTF-16）
    public var previewMatchLocation: Int

    public init(path: String, line: Int, column: Int, length: Int, preview: String, previewMatchLocation: Int) {
        self.path = path
        self.line = line
        self.column = column
        self.length = length
        self.preview = preview
        self.previewMatchLocation = previewMatchLocation
    }
}

public enum ProjectSearch {
    /// プロジェクト内のテキストファイルから文字列または正規表現で検索する
    public static func search(
        query: String,
        in root: URL,
        files: [String],
        options: SearchOptions = SearchOptions(),
        limit: Int = 500
    ) -> [SearchMatch] {
        guard !query.isEmpty else { return [] }
        let regex: NSRegularExpression?
        if options.useRegex {
            let flags: NSRegularExpression.Options = options.caseSensitive ? [] : [.caseInsensitive]
            guard let compiled = try? NSRegularExpression(pattern: query, options: flags) else { return [] }
            regex = compiled
        } else {
            regex = nil
        }

        let filteredFiles = files
            .filter { matchesFilter(path: $0, filter: options.fileFilter) }
            .sorted { lhs, rhs in
                let lSwift = lhs.hasSuffix(".swift")
                let rSwift = rhs.hasSuffix(".swift")
                if lSwift != rSwift { return lSwift }
                return lhs < rhs
            }

        var results: [SearchMatch] = []
        let compareOptions: NSString.CompareOptions = options.caseSensitive ? [] : [.caseInsensitive]

        for relativePath in filteredFiles {
            if results.count >= limit { break }
            let url = root.appendingPathComponent(relativePath)
            guard ProjectScanner.isTextFile(url) else { continue }
            guard let data = try? Data(contentsOf: url), data.count <= 2_000_000 else { continue }
            if data.prefix(4000).contains(0) { continue }
            let text = String(decoding: data, as: UTF8.self)
            let lines = text.components(separatedBy: "\n")

            for (lineIndex, rawLine) in lines.enumerated() {
                if results.count >= limit { break }
                let nsLine = rawLine as NSString
                let lineLength = nsLine.length
                guard lineLength > 0 else { continue }

                var matchRanges: [NSRange] = []
                if let regex {
                    let matches = regex.matches(in: rawLine, range: NSRange(location: 0, length: lineLength))
                    for m in matches where m.range.length > 0 { matchRanges.append(m.range) }
                } else {
                    var searchStart = 0
                    while searchStart < lineLength {
                        let range = nsLine.range(
                            of: query, options: compareOptions,
                            range: NSRange(location: searchStart, length: lineLength - searchStart))
                        if range.location == NSNotFound { break }
                        matchRanges.append(range)
                        searchStart = NSMaxRange(range)
                        if matchRanges.count >= 10 { break }
                    }
                }
                guard !matchRanges.isEmpty else { continue }

                // 先頭のインデントを除いてプレビューを見やすくする
                var trimCount = 0
                while trimCount < lineLength {
                    let c = nsLine.character(at: trimCount)
                    if c == 0x20 || c == 0x09 { trimCount += 1 } else { break }
                }
                let trimmed = nsLine.substring(from: trimCount)
                let trimmedNS = trimmed as NSString
                let trimmedLen = trimmedNS.length

                for range in matchRanges {
                    if results.count >= limit { break }
                    let relativeLoc = max(0, range.location - trimCount)
                    let preview: String
                    let previewLoc: Int
                    // 一致位置が左端から遠いときは、一致の前後を切り出して見せる
                    if relativeLoc > 20 {
                        let windowStart = max(0, relativeLoc - 10)
                        let windowLen = min(200, trimmedLen - windowStart)
                        preview = "…" + trimmedNS.substring(with: NSRange(location: windowStart, length: max(0, windowLen)))
                        previewLoc = 1 + (relativeLoc - windowStart)
                    } else {
                        preview = trimmedLen > 220 ? trimmedNS.substring(to: 220) : trimmed
                        previewLoc = relativeLoc
                    }
                    let previewLen = (preview as NSString).length
                    let clampedLoc = max(0, min(previewLen, previewLoc))
                    let previewMatchLen = min(range.length, max(0, previewLen - clampedLoc))
                    results.append(SearchMatch(
                        path: relativePath,
                        line: lineIndex,
                        column: range.location,
                        length: previewMatchLen > 0 ? previewMatchLen : range.length,
                        preview: preview,
                        previewMatchLocation: clampedLoc
                    ))
                }
            }
        }
        return results
    }

    /// `*.swift` や `Sources/` のような簡易フィルタに一致するか
    public static func matchesFilter(path: String, filter: String) -> Bool {
        let trimmed = filter.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        let parts = trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return true }
        let lowerPath = path.lowercased()
        return parts.contains { pattern in
            let lower = pattern.lowercased()
            if lower.hasPrefix("*.") {
                return lowerPath.hasSuffix(String(lower.dropFirst(1)))
            }
            if lower.hasPrefix(".") {
                return lowerPath.hasSuffix(lower)
            }
            return lowerPath.contains(lower)
        }
    }
}
