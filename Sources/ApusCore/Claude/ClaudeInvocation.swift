import Foundation

/// Claude に許す操作の範囲
public enum AgentMode: String, Sendable, CaseIterable {
    /// 読むだけ。説明や設計の相談
    case ask
    /// プロジェクト内のファイル編集と、swift のビルド・テストまで
    case edit

    public var allowedTools: [String] {
        let read = ["Read", "Grep", "Glob", "LS"]
        switch self {
        case .ask: return read
        case .edit:
            return read + [
                "Edit", "MultiEdit", "Write", "TodoWrite",
                "Bash(swift build:*)", "Bash(swift test:*)", "Bash(swift package describe:*)",
                "Bash(swift package resolve:*)", "Bash(xcodebuild:*)", "Bash(git status:*)",
                "Bash(git diff:*)", "Bash(git log:*)", "Bash(ls:*)",
            ]
        }
    }
}

/// claude の起動引数を組み立てる。プロセスを起こす部分と分けてテストする
public struct ClaudeInvocation: Sendable, Equatable {
    public var prompt: String
    public var mode: AgentMode
    public var model: String?
    public var resumeSessionID: String?
    public var appendSystemPrompt: String?
    /// true なら一切のツールを渡さない（選択範囲の書き換えなど、答えだけ欲しいとき）
    public var toolless: Bool

    public init(
        prompt: String, mode: AgentMode, model: String? = nil, resumeSessionID: String? = nil,
        appendSystemPrompt: String? = nil, toolless: Bool = false
    ) {
        self.prompt = prompt
        self.mode = mode
        self.model = model
        self.resumeSessionID = resumeSessionID
        self.appendSystemPrompt = appendSystemPrompt
        self.toolless = toolless
    }

    /// cc-auto-review と同じ締め付け。dontAsk で利用者の defaultMode を引き継がず、
    /// 作業ディレクトリ（＝開いているプロジェクト）の外は許可の有無によらず拒否する
    public static let lockdownSettings: JSON = [
        "permissions": [
            "blockReadsOutsideWorkingDirectories": true,
            "blockWritesOutsideWorkingDirectories": true,
        ]
    ]

    public var arguments: [String] {
        var args = [
            "-p", prompt,
            "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--permission-mode", "dontAsk",
            "--settings", Self.lockdownSettings.serializedString,
        ]
        if toolless {
            args += ["--tools", ""]
        } else {
            args += ["--allowedTools", mode.allowedTools.joined(separator: ",")]
        }
        if let model, !model.isEmpty { args += ["--model", model] }
        if let resumeSessionID { args += ["--resume", resumeSessionID] }
        if let appendSystemPrompt { args += ["--append-system-prompt", appendSystemPrompt] }
        return args
    }
}
