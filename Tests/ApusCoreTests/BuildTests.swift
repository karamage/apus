import Foundation
import Testing
@testable import ApusCore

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
