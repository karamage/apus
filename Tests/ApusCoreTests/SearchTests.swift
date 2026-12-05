import Foundation
import Testing
@testable import ApusCore

@Test func projectSearchFindsPlainRegexAndFilteredMatches() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("apus-search-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("Sources"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    try """
    struct Alpha {
        let count = 42
        func compute() -> Int { count * 2 }
    }
    """.write(to: root.appendingPathComponent("Sources/Alpha.swift"), atomically: true, encoding: .utf8)
    try "Alpha notes and README\n".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

    let files = ["Sources/Alpha.swift", "README.md"]

    let plain = ProjectSearch.search(query: "alpha", in: root, files: files)
    #expect(plain.count == 2)

    let caseSensitive = ProjectSearch.search(query: "alpha", in: root, files: files, options: SearchOptions(caseSensitive: true))
    #expect(caseSensitive.isEmpty)

    let swiftOnly = ProjectSearch.search(query: "Alpha", in: root, files: files, options: SearchOptions(fileFilter: "*.swift"))
    #expect(swiftOnly.count == 1)
    #expect(swiftOnly[0].path == "Sources/Alpha.swift")
    #expect(swiftOnly[0].line == 0)

    let regex = ProjectSearch.search(query: #"count\s*=\s*\d+"#, in: root, files: files, options: SearchOptions(useRegex: true))
    #expect(regex.count == 1)
    #expect(regex[0].line == 1)
    #expect(regex[0].preview == "let count = 42")
    #expect(regex[0].previewMatchLocation == 4)
}

@Test func navigationHistoryTracksBackForwardAndDeduplicates() {
    var history = NavigationHistory()
    let a = URL(fileURLWithPath: "/tmp/A.swift")
    let b = URL(fileURLWithPath: "/tmp/B.swift")

    #expect(!history.canGoBack)
    history.record(NavLocation(url: a, line: 10, column: 2))
    // 同じファイルの近い行はまとめられる
    history.record(NavLocation(url: a, line: 12, column: 0))
    history.record(NavLocation(url: b, line: 50, column: 4))
    #expect(history.canGoBack)
    #expect(!history.canGoForward)

    let back1 = history.back(from: NavLocation(url: b, line: 90, column: 0))
    #expect(back1?.url.lastPathComponent == "B.swift")
    #expect(back1?.line == 50)
    #expect(history.canGoForward)

    let back2 = history.back(from: back1)
    #expect(back2?.url.lastPathComponent == "A.swift")
    #expect(back2?.line == 12)

    let fwd = history.forward(from: back2)
    #expect(fwd?.url.lastPathComponent == "B.swift")
    #expect(fwd?.line == 50)
}

@Test func fileReferenceParserResolvesRelativePathsAndLines() {
    let files = [
        "Sources/Apus/Editor/EditorView.swift",
        "Sources/ApusCore/Syntax/SwiftLexer.swift",
        "Package.swift",
    ]
    let full = FileReferenceParser.resolve("Sources/Apus/Editor/EditorView.swift:42", files: files)
    #expect(full?.path == "Sources/Apus/Editor/EditorView.swift")
    #expect(full?.line == 41)

    let short = FileReferenceParser.resolve("SwiftLexer.swift:10:4", files: files)
    #expect(short?.path == "Sources/ApusCore/Syntax/SwiftLexer.swift")
    #expect(short?.line == 9)

    let bare = FileReferenceParser.resolve("Package.swift", files: files)
    #expect(bare?.path == "Package.swift")
    #expect(bare?.line == nil)

    #expect(FileReferenceParser.resolve("not a file reference", files: files) == nil)
    #expect(FileReferenceParser.resolve("Missing.swift:3", files: files) == nil)
}
