import Foundation
import Testing
@testable import ApusCore

@Test func pathMerging() {
    #expect(Environment.mergePath("/a:/b", "/b:/c", "") == "/a:/b:/c")
}

@Test func pathKeysMatchAcrossPrivateSymlink() {
    #expect(PathKey.of("/private/tmp/a/b.swift") == PathKey.of(URL(fileURLWithPath: "/tmp/a/b.swift").standardizedFileURL))
    #expect(PathKey.of("/private/var/folders/x") == "/var/folders/x")
    #expect(PathKey.of("/Users/me/../me/p") == "/Users/me/p")
    #expect(PathKey.of("/privatefoo/tmp") == "/privatefoo/tmp")
}
