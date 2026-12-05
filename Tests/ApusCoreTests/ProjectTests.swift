import Foundation
import Testing
@testable import ApusCore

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

@Test func pathKeysMatchAcrossPrivateSymlink() {
    #expect(PathKey.of("/private/tmp/a/b.swift") == PathKey.of(URL(fileURLWithPath: "/tmp/a/b.swift").standardizedFileURL))
    #expect(PathKey.of("/private/var/folders/x") == "/var/folders/x")
    #expect(PathKey.of("/Users/me/../me/p") == "/Users/me/p")
    #expect(PathKey.of("/privatefoo/tmp") == "/privatefoo/tmp")
}
