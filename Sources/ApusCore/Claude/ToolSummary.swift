import Foundation

/// ツール呼び出しを 1 行で言い表す。画面の作業ログに使う
public enum ToolSummary {
    public static func filePath(_ input: JSON) -> String? {
        input["file_path"]?.string ?? input["notebook_path"]?.string ?? input["path"]?.string
    }

    public static func describe(name: String, input: JSON) -> String {
        let file = filePath(input).map { ($0 as NSString).lastPathComponent }
        switch name {
        case "Read": return file.map { L("Read {0}", $0) } ?? L("Read")
        case "Edit", "MultiEdit": return file.map { L("Edit {0}", $0) } ?? L("Edit")
        case "Write": return file.map { L("Write {0}", $0) } ?? L("Write")
        case "Bash":
            let command = input["command"]?.string ?? ""
            return "$ " + String(command.split(separator: "\n").first ?? "").prefix(80)
        case "Grep":
            let pattern = input["pattern"]?.string ?? ""
            return L("Search “{0}”", pattern)
        case "Glob":
            let pattern = input["pattern"]?.string ?? ""
            return L("Find {0}", pattern)
        case "WebFetch":
            let url = input["url"]?.string ?? ""
            return L("Fetch {0}", url)
        case "WebSearch":
            let query = input["query"]?.string ?? ""
            return L("Search web “{0}”", query)
        case "Task", "Agent":
            let task = input["description"]?.string ?? L("subtask")
            return L("Delegate: {0}", task)
        case "TodoWrite": return L("Update plan")
        default: return name
        }
    }

    public static func isMutating(_ name: String) -> Bool {
        ["Edit", "MultiEdit", "Write", "NotebookEdit"].contains(name)
    }
}
