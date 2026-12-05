import Foundation

/// Git の状態。プロセスを起こさずに分かるもの（ブランチ名）は .git を直接読む
public enum GitInfo {
    public static func branch(at root: URL) -> String? {
        let head = root.appendingPathComponent(".git/HEAD")
        guard let text = try? String(contentsOf: head, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("ref: refs/heads/") { return String(trimmed.dropFirst("ref: refs/heads/".count)) }
        return String(trimmed.prefix(7))
    }

    public enum Change: Character, Sendable {
        case modified = "M", added = "A", deleted = "D", untracked = "?", renamed = "R"
    }

    /// `git status --porcelain` を解釈する。キーはルートからの相対パス
    public static func parseStatus(_ output: String) -> [String: Change] {
        var result: [String: Change] = [:]
        for line in output.split(separator: "\n") where line.count > 3 {
            let code = line.prefix(2)
            var path = String(line.dropFirst(3))
            if let arrow = path.range(of: " -> ") { path = String(path[arrow.upperBound...]) }
            if path.hasPrefix("\""), path.hasSuffix("\"") { path = String(path.dropFirst().dropLast()) }
            let change: Change
            if code == "??" {
                change = .untracked
            } else if code.contains("A") {
                change = .added
            } else if code.contains("D") {
                change = .deleted
            } else if code.contains("R") {
                change = .renamed
            } else {
                change = .modified
            }
            result[path] = change
        }
        return result
    }
}
