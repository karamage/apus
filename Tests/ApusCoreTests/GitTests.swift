import Foundation
import Testing
@testable import ApusCore

@Test func porcelainParsesBranchRenamesAndBothSides() {
    let output = "## main...origin/main [ahead 2, behind 1]\0 M Sources/A.swift\0?? new file.swift\0R  moved.swift\0old.swift\0A  added.swift\0MM both.swift\0UU conflict.swift\0"
    let status = GitInfo.parsePorcelain(output)
    #expect(status.branch == "main")
    #expect(status.upstream == "origin/main")
    #expect(status.ahead == 2)
    #expect(status.behind == 1)
    #expect(status.files.count == 6)
    let changes = status.changes
    #expect(changes["Sources/A.swift"] == .modified)
    #expect(changes["new file.swift"] == .untracked)
    #expect(changes["moved.swift"] == .renamed)
    #expect(changes["added.swift"] == .added)
    #expect(changes["conflict.swift"] == .conflicted)
    #expect(status.files.first { $0.path == "moved.swift" }?.originalPath == "old.swift")
    // MM はステージ側と作業ツリー側の両方に出る
    #expect(status.staged.map(\.path) == ["moved.swift", "added.swift", "both.swift"])
    #expect(status.unstaged.map(\.path) == ["Sources/A.swift", "new file.swift", "both.swift", "conflict.swift"])
}

@Test func porcelainHeaderVariants() {
    #expect(GitInfo.parsePorcelain("## No commits yet on main\0").branch == "main")
    #expect(GitInfo.parsePorcelain("## HEAD (no branch)\0").branch == nil)
    let local = GitInfo.parsePorcelain("## feature\0")
    #expect(local.branch == "feature")
    #expect(local.upstream == nil)
    #expect(local.ahead == 0)
}

@Test func lineMarksClassifyAddedModifiedAndDeleted() {
    let base = "a\nb\nc\nd\ne"
    // b を書き換え、d を消し、末尾に f を足す
    let marks = GitInfo.lineMarks(base: base, current: "a\nB\nc\ne\nf")
    #expect(marks[0] == nil)
    #expect(marks[1] == .modified)
    #expect(marks[2] == nil)
    #expect(marks[3] == .deletedAbove)
    #expect(marks[4] == .added)
    #expect(GitInfo.lineMarks(base: base, current: base).isEmpty)
    #expect(GitInfo.lineMarks(base: "a\nb", current: "a")[0] == .deletedAbove)
}

@Test func foldingKeepsContextAroundChanges() {
    let old = (1...20).map { "line \($0)" }.joined(separator: "\n")
    let new = old.replacingOccurrences(of: "line 10\n", with: "line ten\n")
    let folded = LineDiff.folded(LineDiff.diff(old: old, new: new), context: 2)
    #expect(folded.first?.kind == .fold)
    #expect(folded.first?.hidden == 7)
    #expect(folded.last?.kind == .fold)
    #expect(folded.last?.hidden == 8)
    #expect(folded.filter { $0.kind == .same }.count == 4)
    #expect(LineDiff.folded(LineDiff.diff(old: old, new: old)).count == 1)
}

@Test func repositoryStagesCommitsAndDiscards() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("apus-git-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let repo = GitRepository(root: root)
    try repo.run(["init", "-q", "-b", "main"])
    try repo.run(["config", "user.email", "test@example.com"])
    try repo.run(["config", "user.name", "Test"])
    try "one\ntwo\n".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)

    #expect(repo.status()?.files.first?.isUntracked == true)
    try repo.stage(["a.txt"])
    #expect(repo.status()?.staged.map(\.path) == ["a.txt"])
    try repo.unstage(["a.txt"])
    #expect(repo.status()?.staged.isEmpty == true)
    try repo.stageAll()
    try repo.commit(message: "first")
    #expect(repo.headText("a.txt") == "one\ntwo\n")
    #expect(repo.status()?.files.isEmpty == true)

    try "one\n2\n".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    let file = try #require(repo.status()?.files.first)
    #expect(file.worktree == "M")
    let texts = repo.diffTexts(for: file, staged: false)
    #expect(texts.old == "one\ntwo\n")
    #expect(texts.new == "one\n2\n")
    try repo.discard(file)
    #expect(repo.workingText("a.txt") == "one\ntwo\n")

    try "x".write(to: root.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    try repo.discard(try #require(repo.status()?.files.first))
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("b.txt").path))

    try repo.createBranch("feature")
    #expect(Set(repo.localBranches()) == ["main", "feature"])
    #expect(repo.status()?.branch == "feature")
}
