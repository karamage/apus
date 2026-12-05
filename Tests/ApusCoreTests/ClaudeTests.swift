import Foundation
import Testing
@testable import ApusCore

@Test func parsesRealStreamFixture() throws {
    let url = try #require(Bundle.module.url(forResource: "stream", withExtension: "jsonl", subdirectory: "Fixtures"))
    let text = try String(contentsOf: url, encoding: .utf8)
    let parser = ClaudeEventParser()
    let events = text.split(separator: "\n").flatMap { parser.parse(line: String($0)) }

    guard case .started(let session, _) = events.first else {
        Issue.record("first event should be .started")
        return
    }
    #expect(!session.isEmpty)
    #expect(events.contains { if case .toolUse(_, "Read", L("Read {0}", "a.swift"), "/work/demo/a.swift") = $0 { return true }; return false })
    #expect(events.contains { if case .toolResult(_, false, let p) = $0 { return p.contains("let x = 1") }; return false })
    let streamed = events.compactMap { if case .textDelta(let t) = $0 { return t }; return nil }.joined()
    let completed = events.compactMap { if case .textComplete(let t) = $0 { return t }; return nil }.last
    #expect(!streamed.isEmpty)
    #expect(streamed == completed)
    guard case .finished(let result) = events.last else {
        Issue.record("last event should be .finished")
        return
    }
    #expect(result.isError == false)
    #expect(result.costUSD > 0)
}

@Test func invocationIsLockedDown() {
    let args = ClaudeInvocation(prompt: "hi", mode: .edit, model: "sonnet", resumeSessionID: "abc").arguments
    #expect(args.starts(with: ["-p", "hi"]))
    #expect(args.contains("dontAsk"))
    let settings = args[args.firstIndex(of: "--settings")! + 1]
    #expect(settings.contains("blockWritesOutsideWorkingDirectories"))
    let tools = args[args.firstIndex(of: "--allowedTools")! + 1]
    #expect(tools.contains("Edit"))
    #expect(!tools.contains("Bash,") && !tools.hasSuffix("Bash"))
    #expect(args.contains("--resume"))

    let ask = ClaudeInvocation(prompt: "hi", mode: .ask).arguments
    let askTools = ask[ask.firstIndex(of: "--allowedTools")! + 1]
    #expect(!askTools.contains("Edit"))

    let toolless = ClaudeInvocation(prompt: "x", mode: .edit, toolless: true).arguments
    #expect(toolless[toolless.firstIndex(of: "--tools")! + 1] == "")
    #expect(!toolless.contains("--allowedTools"))
}

@Test func subagentMessagesAreHidden() {
    let line = #"{"type":"assistant","parent_tool_use_id":"toolu_1","message":{"content":[{"type":"text","text":"inner"}]}}"#
    #expect(ClaudeEventParser().parse(line: line).isEmpty)
}
