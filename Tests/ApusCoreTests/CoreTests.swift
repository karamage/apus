import Foundation
import Testing
@testable import ApusCore

// MARK: Fuzzy

@Test func fuzzyPrefersFileNameAndBoundaries() {
    let files = ["Sources/App/Views/EditorView.swift", "Sources/App/Everything.swift", "Tests/EditorTests.swift", "README.md"]
    let ranked = Fuzzy.rank("edv", files) { $0 }
    #expect(ranked.first?.item == "Sources/App/Views/EditorView.swift")
    #expect(Fuzzy.match("xyz", in: "EditorView.swift") == nil)
}

@Test func fuzzyCamelCase() {
    let ranked = Fuzzy.rank("cp", ["CommandPalette.swift", "Completion.swift", "Clip.swift"]) { $0 }
    #expect(ranked.first?.item == "CommandPalette.swift")
}

@Test func fuzzyPositionsPointAtMatches() {
    let match = Fuzzy.match("ab", in: "a_b")
    #expect(match?.positions == [0, 2])
}

// MARK: JSON-RPC

@Test func framerSplitsAcrossChunks() {
    var framer = JSONRPCFramer()
    let one = JSONRPCFramer.encode(["id": 1, "result": "ok"])
    let two = JSONRPCFramer.encode(["method": "x", "params": ["日本語": true]])
    var joined = one
    joined.append(two)
    let cut = one.count + 5
    let first = framer.append(joined.prefix(cut))
    #expect(first.count == 1)
    #expect(first[0]["result"]?.string == "ok")
    let second = framer.append(joined.suffix(from: cut))
    #expect(second.count == 1)
    #expect(second[0]["params"]?["日本語"]?.bool == true)
}

@Test func jsonDistinguishesBoolFromNumber() {
    let json = JSON.parse(#"{"a":true,"b":1,"c":1.5,"d":null,"e":[1,"x"]}"#)
    #expect(json?["a"] == .bool(true))
    #expect(json?["b"]?.int == 1)
    #expect(json?["c"]?.number == 1.5)
    #expect(json?["d"]?.isNull == true)
    #expect(json?["e"]?[1]?.string == "x")
}

@Test func snippetExpansion() {
    let expanded = Snippet.expand("append(${1:contentsOf: Sequence})")
    #expect(expanded.text == "append(contentsOf: Sequence)")
    #expect(expanded.cursor == 7)
    #expect(Snippet.expand("foo($0)").text == "foo()")
    #expect(Snippet.expand(#"price \$5"#).text == "price $5")
}

// MARK: Claude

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
    #expect(events.contains { if case .toolUse(_, "Read", "Read a.swift", "/work/demo/a.swift") = $0 { return true }; return false })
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

// MARK: Build

@Test func parsesCompilerDiagnostics() {
    let issue = BuildOutputParser.parse(line: "/tmp/p/Sources/A.swift:12:7: error: cannot find 'x' in scope")
    #expect(issue?.path == "/tmp/p/Sources/A.swift")
    #expect(issue?.line == 12)
    #expect(issue?.column == 7)
    #expect(issue?.severity == .error)
    #expect(issue?.message == "cannot find 'x' in scope")
    #expect(BuildOutputParser.parse(line: "Compiling A.swift")?.path == nil)
    #expect(BuildOutputParser.parse(line: "/a/b.swift:3: warning: w")?.column == 1)
}

@Test func plannerPicksCommands() {
    #expect(BuildPlanner.command(for: .test, kind: .swiftPackage, activeFile: nil)?.display == "swift test")
    let proj = URL(fileURLWithPath: "/x/App.xcodeproj")
    #expect(BuildPlanner.command(for: .build, kind: .xcodeProject(proj), activeFile: nil, scheme: "App")?.display
        == "xcodebuild -project App.xcodeproj -scheme App build")
    let script = URL(fileURLWithPath: "/x/hello.swift")
    #expect(BuildPlanner.command(for: .run, kind: .folder, activeFile: script)?.display == "swift hello.swift")
    #expect(BuildPlanner.command(for: .run, kind: .folder, activeFile: nil) == nil)
}

@Test func gitStatusParsing() {
    let status = GitInfo.parseStatus(" M Sources/A.swift\n?? new.swift\nR  old.swift -> moved.swift\nA  added.swift\n")
    #expect(status["Sources/A.swift"] == .modified)
    #expect(status["new.swift"] == .untracked)
    #expect(status["moved.swift"] == .renamed)
    #expect(status["added.swift"] == .added)
}

@Test func pathMerging() {
    #expect(Environment.mergePath("/a:/b", "/b:/c", "") == "/a:/b:/c")
}

// MARK: Diff

@Test func lineDiffFindsMinimalEdit() {
    let lines = LineDiff.diff(old: "a\nb\nc\nd", new: "a\nB\nc\nd\ne")
    #expect(lines.map(\.kind) == [.same, .removed, .added, .same, .same, .added])
    #expect(LineDiff.stats(lines) == (2, 1))
    #expect(lines[2].newNumber == 2)
    #expect(lines[1].oldNumber == 2)
}

@Test func lineDiffHandlesEmptySides() {
    #expect(LineDiff.diff(old: "", new: "x").map(\.kind) == [.removed, .added])
    #expect(LineDiff.diff(old: "same", new: "same").allSatisfy { $0.kind == .same })
}

@Test func snapshotDetectsAndRevertsChanges() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("apus-snap-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("Sources"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = root.appendingPathComponent("Sources/A.swift")
    let b = root.appendingPathComponent("B.swift")
    try "let a = 1\n".write(to: a, atomically: true, encoding: .utf8)
    try "let b = 1\n".write(to: b, atomically: true, encoding: .utf8)

    let snapshot = ProjectSnapshot.capture(root)
    try "let a = 2\n".write(to: a, atomically: true, encoding: .utf8)
    try FileManager.default.removeItem(at: b)
    let c = root.appendingPathComponent("C.swift")
    try "new\n".write(to: c, atomically: true, encoding: .utf8)

    let changes = snapshot.changes(touched: [c.path])
    #expect(changes.map(\.path) == ["B.swift", "C.swift", "Sources/A.swift"])
    #expect(changes.first { $0.path == "C.swift" }?.kind == .added)

    for change in changes { try snapshot.revert(change) }
    #expect(try String(contentsOf: a, encoding: .utf8) == "let a = 1\n")
    #expect(FileManager.default.fileExists(atPath: b.path))
    #expect(!FileManager.default.fileExists(atPath: c.path))
}

@Test func pathKeysMatchAcrossPrivateSymlink() {
    #expect(PathKey.of("/private/tmp/a/b.swift") == PathKey.of(URL(fileURLWithPath: "/tmp/a/b.swift").standardizedFileURL))
    #expect(PathKey.of("/private/var/folders/x") == "/var/folders/x")
    #expect(PathKey.of("/Users/me/../me/p") == "/Users/me/p")
    #expect(PathKey.of("/privatefoo/tmp") == "/privatefoo/tmp")
}

@Test func xcodeSchemeParsing() {
    let project = #"{"project":{"name":"App","schemes":["App","AppTests"],"targets":["App"]}}"#
    #expect(XcodeProject.firstScheme(fromListJSON: project) == "App")
    let workspace = #"{"workspace":{"name":"W","schemes":["Main"]}}"#
    #expect(XcodeProject.firstScheme(fromListJSON: workspace) == "Main")
    #expect(XcodeProject.firstScheme(fromListJSON: "Xcode not installed") == nil)
}

@Test func simulatorScriptQuotesNames() {
    let script = XcodeProject.simulatorRunScript(container: URL(fileURLWithPath: "/p/My App.xcodeproj"), scheme: "It's")
    #expect(script.contains("-project 'My App.xcodeproj'"))
    #expect(script.contains(#"-scheme 'It'\''s'"#))
    #expect(script.contains("simctl launch"))
}

@Test func detectsIOSProjects() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("apus-ios-\(UUID().uuidString)")
    let proj = root.appendingPathComponent("App.xcodeproj")
    try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try "SDKROOT = iphoneos;".write(to: proj.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)
    #expect(XcodeProject.targetsIOS(proj))
    try "SDKROOT = macosx;".write(to: proj.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)
    #expect(!XcodeProject.targetsIOS(proj))
}

@Test func findsXcodeWhenCommandLineToolsAreSelected() {
    let has: (String) -> Bool = { $0.hasPrefix("/Applications/") }
    let clt = "/Library/Developer/CommandLineTools"
    // CommandLineTools が選ばれていても /Applications の Xcode を使う
    #expect(Toolchain.resolveXcodeDeveloperDir(environment: nil, selected: clt, applications: ["/Applications/Xcode.app"], hasXcodebuild: has)
        == "/Applications/Xcode.app/Contents/Developer")
    // Xcode.app を優先し、ベータは最後
    #expect(Toolchain.resolveXcodeDeveloperDir(environment: nil, selected: clt,
        applications: ["/Applications/Xcode-beta.app", "/Applications/Xcode_16.4.app", "/Applications/Xcode.app"], hasXcodebuild: has)
        == "/Applications/Xcode.app/Contents/Developer")
    #expect(Toolchain.resolveXcodeDeveloperDir(environment: nil, selected: clt,
        applications: ["/Applications/Xcode-beta.app", "/Applications/Xcode_16.4.app"], hasXcodebuild: has)
        == "/Applications/Xcode_16.4.app/Contents/Developer")
    // 利用者が選んだもの、DEVELOPER_DIR の指定はそのまま尊重する
    #expect(Toolchain.resolveXcodeDeveloperDir(environment: nil, selected: "/Applications/Xcode-beta.app/Contents/Developer",
        applications: ["/Applications/Xcode.app"], hasXcodebuild: has) == "/Applications/Xcode-beta.app/Contents/Developer")
    #expect(Toolchain.resolveXcodeDeveloperDir(environment: "/Applications/X.app/Contents/Developer", selected: clt,
        applications: ["/Applications/Xcode.app"], hasXcodebuild: has) == "/Applications/X.app/Contents/Developer")
    #expect(Toolchain.resolveXcodeDeveloperDir(environment: nil, selected: clt, applications: [], hasXcodebuild: has) == nil)
}

@Test func picksSimulator() {
    let list = #"""
    {"devices":{
      "com.apple.CoreSimulator.SimRuntime.iOS-18-0":[{"name":"iPhone 15","udid":"OLD","state":"Shutdown"}],
      "com.apple.CoreSimulator.SimRuntime.iOS-26-2":[{"name":"iPad Air","udid":"PAD","state":"Shutdown"},{"name":"iPhone 17","udid":"NEW","state":"Shutdown"}]
    }}
    """#
    #expect(XcodeProject.preferredSimulator(fromListJSON: list) == "NEW")
    let booted = list.replacingOccurrences(of: #""udid":"OLD","state":"Shutdown""#, with: #""udid":"OLD","state":"Booted""#)
    #expect(XcodeProject.preferredSimulator(fromListJSON: booted) == "OLD")
    #expect(XcodeProject.preferredSimulator(fromListJSON: "nope") == nil)
}

@Test func xcodeFallbackFlags() {
    let pbx = "IPHONEOS_DEPLOYMENT_TARGET = 17.0;\nIPHONEOS_DEPLOYMENT_TARGET = \"16.4\";\nIPHONEOS_DEPLOYMENT_TARGET = 18.2;"
    #expect(XcodeProject.iosDeploymentTarget(pbxproj: pbx) == "16.4")
    #expect(XcodeProject.iosDeploymentTarget(pbxproj: "SDKROOT = macosx;") == nil)
    let flags = XcodeProject.fallbackSwiftFlags(
        sources: ["/p/App/App.swift", "/p/App/Model.swift", "/p/AppTests/AppTests.swift"],
        iosSDK: "/sdk/iPhoneSimulator.sdk", deploymentTarget: "16.4", arch: "arm64")
    #expect(flags == ["-parse-as-library", "-sdk", "/sdk/iPhoneSimulator.sdk", "-target", "arm64-apple-ios16.4-simulator",
                      "/p/App/App.swift", "/p/App/Model.swift"])
    #expect(XcodeProject.fallbackSwiftFlags(sources: [], iosSDK: nil, deploymentTarget: nil, arch: "arm64") == ["-parse-as-library"])
}
