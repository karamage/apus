import Foundation

/// `claude -p --output-format stream-json --include-partial-messages` の 1 行を、画面が使う形に直したもの
public enum ClaudeEvent: Sendable, Equatable {
    case started(sessionID: String, model: String?)
    /// 応答本文の差分。--include-partial-messages の text_delta から来る
    case textDelta(String)
    /// 考えている最中であることだけを伝える（中身は表示しない）
    case thinking
    case toolUse(id: String, name: String, summary: String, filePath: String?)
    case toolResult(id: String, isError: Bool, preview: String)
    /// 1 メッセージ分の本文が確定した。差分を取りこぼしたときの答え合わせに使う
    case textComplete(String)
    case finished(ClaudeResult)
}

public struct ClaudeResult: Sendable, Equatable {
    public var isError: Bool
    public var text: String
    public var sessionID: String?
    public var durationMs: Int
    public var costUSD: Double
    public var turns: Int

    public init(isError: Bool, text: String, sessionID: String?, durationMs: Int, costUSD: Double, turns: Int) {
        self.isError = isError
        self.text = text
        self.sessionID = sessionID
        self.durationMs = durationMs
        self.costUSD = costUSD
        self.turns = turns
    }
}

public struct ClaudeEventParser: Sendable {
    public init() {}

    public func parse(line: String) -> [ClaudeEvent] {
        guard let json = JSON.parse(line) else { return [] }
        return parse(json)
    }

    public func parse(_ json: JSON) -> [ClaudeEvent] {
        switch json["type"]?.string {
        case "system":
            if json["subtype"]?.string == "init", let session = json["session_id"]?.string {
                return [.started(sessionID: session, model: json["model"]?.string)]
            }
            return []
        case "stream_event":
            let event = json["event"]
            if event?["type"]?.string == "content_block_delta" {
                let delta = event?["delta"]
                switch delta?["type"]?.string {
                case "text_delta":
                    if let text = delta?["text"]?.string, !text.isEmpty { return [.textDelta(text)] }
                case "thinking_delta":
                    return [.thinking]
                default:
                    break
                }
            }
            if event?["type"]?.string == "content_block_start",
                event?["content_block"]?["type"]?.string == "thinking"
            {
                return [.thinking]
            }
            return []
        case "assistant":
            // サブエージェントの中の発言は、親の会話に混ぜない
            if let parent = json["parent_tool_use_id"]?.string, !parent.isEmpty { return [] }
            var events: [ClaudeEvent] = []
            for block in json["message"]?["content"]?.array ?? [] {
                switch block["type"]?.string {
                case "tool_use":
                    let name = block["name"]?.string ?? "tool"
                    let input = block["input"] ?? .null
                    events.append(
                        .toolUse(
                            id: block["id"]?.string ?? UUID().uuidString, name: name,
                            summary: ToolSummary.describe(name: name, input: input),
                            filePath: ToolSummary.filePath(input)))
                case "text":
                    if let text = block["text"]?.string { events.append(.textComplete(text)) }
                default:
                    break
                }
            }
            return events
        case "user":
            var events: [ClaudeEvent] = []
            for block in json["message"]?["content"]?.array ?? [] where block["type"]?.string == "tool_result" {
                let preview: String
                if let text = block["content"]?.string {
                    preview = text
                } else {
                    preview = (block["content"]?.array ?? []).compactMap { $0["text"]?.string }.joined(separator: "\n")
                }
                events.append(
                    .toolResult(
                        id: block["tool_use_id"]?.string ?? "", isError: block["is_error"]?.bool ?? false,
                        preview: String(preview.prefix(400))))
            }
            return events
        case "result":
            return [
                .finished(
                    ClaudeResult(
                        isError: json["is_error"]?.bool ?? (json["subtype"]?.string != "success"),
                        text: json["result"]?.string ?? "",
                        sessionID: json["session_id"]?.string,
                        durationMs: json["duration_ms"]?.int ?? 0,
                        costUSD: json["total_cost_usd"]?.number ?? 0,
                        turns: json["num_turns"]?.int ?? 0))
            ]
        default:
            return []
        }
    }
}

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

/// 1 回の claude 実行。イベントはメインスレッドへ渡す前提で、呼び出し元のキューで受ける
public final class ClaudeRun: @unchecked Sendable {
    private var process: StreamingProcess?
    private let parser = ClaudeEventParser()
    private let lock = NSLock()
    private var stderrTail: [String] = []
    private var sawResult = false
    public private(set) var cancelled = false

    public init() {}

    public static var isAvailable: Bool { Environment.which("claude") != nil }

    public func start(
        _ invocation: ClaudeInvocation, cwd: String, environment: [String: String]? = nil,
        onEvent: @escaping @Sendable (ClaudeEvent) -> Void,
        onFailure: @escaping @Sendable (String) -> Void
    ) {
        let process = StreamingProcess(
            executable: "claude", arguments: invocation.arguments, cwd: cwd, environment: environment,
            onLine: { [weak self] stream, line in
                guard let self else { return }
                if stream == .stderr {
                    self.lock.lock()
                    self.stderrTail.append(line)
                    if self.stderrTail.count > 30 { self.stderrTail.removeFirst() }
                    self.lock.unlock()
                    return
                }
                for event in self.parser.parse(line: line) {
                    if case .finished = event {
                        self.lock.lock()
                        self.sawResult = true
                        self.lock.unlock()
                    }
                    onEvent(event)
                }
            },
            onExit: { [weak self] code in
                guard let self else { return }
                self.lock.lock()
                let sawResult = self.sawResult
                let tail = self.stderrTail.joined(separator: "\n")
                let cancelled = self.cancelled
                self.lock.unlock()
                if !sawResult {
                    if cancelled {
                        onFailure("Stopped.")
                    } else {
                        onFailure(tail.isEmpty ? "claude exited with code \(code)." : tail)
                    }
                }
            })
        self.process = process
        do {
            try process.start()
        } catch {
            onFailure("Could not start claude: \(error.localizedDescription)")
        }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
        process?.terminate()
    }
}
