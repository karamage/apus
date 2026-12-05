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
