import Foundation

/// ツール呼び出しを 1 行で言い表す。画面の作業ログに使う
public enum ToolSummary {
    public static func filePath(_ input: JSON) -> String? {
        input["file_path"]?.string ?? input["notebook_path"]?.string ?? input["path"]?.string
    }

    public static func describe(name: String, input: JSON) -> String {
        let file = filePath(input).map { ($0 as NSString).lastPathComponent }
        switch name {
        case "Read": return file.map { "Read \($0)" } ?? "Read"
        case "Edit", "MultiEdit": return file.map { "Edit \($0)" } ?? "Edit"
        case "Write": return file.map { "Write \($0)" } ?? "Write"
        case "Bash":
            let command = input["command"]?.string ?? ""
            return "$ " + String(command.split(separator: "\n").first ?? "").prefix(80)
        case "Grep": return "Search “\(input["pattern"]?.string ?? "")”"
        case "Glob": return "Find \(input["pattern"]?.string ?? "")"
        case "WebFetch": return "Fetch \(input["url"]?.string ?? "")"
        case "WebSearch": return "Search web “\(input["query"]?.string ?? "")”"
        case "Task", "Agent": return "Delegate: \(input["description"]?.string ?? "subtask")"
        case "TodoWrite": return "Update plan"
        default: return name
        }
    }

    public static func isMutating(_ name: String) -> Bool {
        ["Edit", "MultiEdit", "Write", "NotebookEdit"].contains(name)
    }
}
