import Foundation
import Testing
@testable import ApusCore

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
