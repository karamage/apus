import Foundation
import Testing
@testable import ApusCore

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
