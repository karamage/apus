import Foundation

/// コンパイラの出力 `path:line:col: error: message` を拾う
public struct BuildIssue: Sendable, Hashable {
    public var path: String
    public var line: Int
    public var column: Int
    public var severity: DiagnosticSeverity
    public var message: String
}

public enum BuildOutputParser {
    private static let pattern = try! NSRegularExpression(
        pattern: #"^(/[^:]+):(\d+):(?:(\d+):)?\s*(error|warning|note):\s*(.*)$"#)

    public static func parse(line: String) -> BuildIssue? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = pattern.firstMatch(in: line, range: range) else { return nil }
        func group(_ i: Int) -> String? {
            guard let r = Range(match.range(at: i), in: line) else { return nil }
            return String(line[r])
        }
        guard let path = group(1), let lineNumber = group(2).flatMap(Int.init), let level = group(4),
            let message = group(5)
        else { return nil }
        let severity: DiagnosticSeverity
        switch level {
        case "error": severity = .error
        case "warning": severity = .warning
        default: severity = .information
        }
        return BuildIssue(
            path: path, line: lineNumber, column: group(3).flatMap(Int.init) ?? 1, severity: severity,
            message: message)
    }
}
