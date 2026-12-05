import Foundation

/// Git の状態。プロセスを起こさずに分かるもの（ブランチ名）は .git を直接読む
public enum GitInfo {
    public static func branch(at root: URL) -> String? {
        let head = root.appendingPathComponent(".git/HEAD")
        guard let text = try? String(contentsOf: head, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("ref: refs/heads/") { return String(trimmed.dropFirst("ref: refs/heads/".count)) }
        return String(trimmed.prefix(7))
    }

    public enum Change: Character, Sendable {
        case modified = "M", added = "A", deleted = "D", untracked = "?", renamed = "R", conflicted = "U"
    }

    /// `git status --porcelain=v1 -b -z -uall` を解釈する。
    /// -z なのでパスは引用されず、改名は「新しいパス NUL 元のパス」の順に並ぶ
    public static func parsePorcelain(_ output: String) -> GitStatus {
        var status = GitStatus()
        var fields = output.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)[...]
        while let field = fields.popFirst() {
            if field.hasPrefix("## ") {
                status.parseHeader(String(field.dropFirst(3)))
                continue
            }
            guard field.count > 3 else { continue }
            let chars = Array(field.prefix(2))
            var file = GitFileStatus(path: String(field.dropFirst(3)), index: chars[0], worktree: chars[1])
            if chars[0] == "R" || chars[0] == "C" { file.originalPath = fields.popFirst() }
            status.files.append(file)
        }
        return status
    }

    /// エディタの行の横に出す印。key は 0 始まりの（今のテキストの）行番号
    public enum LineMark: Equatable, Sendable { case added, modified, deletedAbove }

    /// HEAD の内容と今のテキストを比べ、変わった行に印を付ける。
    /// 消えた行の後に足された行は「変更」、足しただけなら「追加」、消しただけなら次の行に「この上で削除」
    public static func lineMarks(base: String, current: String) -> [Int: LineMark] {
        let lines = LineDiff.diff(old: base, new: current)
        var marks: [Int: LineMark] = [:]
        var pendingRemoved = 0
        var nextNew = 0
        for line in lines {
            switch line.kind {
            case .removed:
                pendingRemoved += 1
            case .added:
                marks[nextNew] = pendingRemoved > 0 ? .modified : .added
                if pendingRemoved > 0 { pendingRemoved -= 1 }
                nextNew += 1
            case .same, .fold:
                if pendingRemoved > 0, marks[nextNew] == nil { marks[nextNew] = .deletedAbove }
                pendingRemoved = 0
                nextNew += 1
            }
        }
        // ファイルの末尾が消えたときは最後の行に付ける
        if pendingRemoved > 0 {
            let last = max(0, nextNew - 1)
            if marks[last] == nil { marks[last] = .deletedAbove }
        }
        return marks
    }
}

/// `git status` の 1 行。index は X（ステージ側）、worktree は Y（作業ツリー側）
public struct GitFileStatus: Equatable, Sendable {
    public var path: String
    public var originalPath: String?
    public var index: Character
    public var worktree: Character

    public init(path: String, originalPath: String? = nil, index: Character, worktree: Character) {
        self.path = path
        self.originalPath = originalPath
        self.index = index
        self.worktree = worktree
    }

    public var isUntracked: Bool { index == "?" }
    public var isConflicted: Bool {
        index == "U" || worktree == "U" || (index == "A" && worktree == "A") || (index == "D" && worktree == "D")
    }
    /// ステージされた変更がある
    public var isStaged: Bool { !isUntracked && !isConflicted && index != " " }
    /// まだステージしていない変更がある（未追跡も含む）
    public var hasUnstaged: Bool { isUntracked || isConflicted || worktree != " " }

    /// サイドバーに出す 1 文字。作業ツリー側を優先して、いちばん目立つ変化を選ぶ
    public var change: GitInfo.Change {
        if isUntracked { return .untracked }
        if isConflicted { return .conflicted }
        if index == "A" { return .added }
        if index == "D" || worktree == "D" { return .deleted }
        if index == "R" { return .renamed }
        return .modified
    }
}

public struct GitStatus: Equatable, Sendable {
    public var branch: String?
    public var upstream: String?
    public var ahead = 0
    public var behind = 0
    public var files: [GitFileStatus] = []

    public init() {}

    public var staged: [GitFileStatus] { files.filter(\.isStaged) }
    public var unstaged: [GitFileStatus] { files.filter(\.hasUnstaged) }

    /// サイドバー用。キーはルートからの相対パス
    public var changes: [String: GitInfo.Change] {
        var result: [String: GitInfo.Change] = [:]
        for file in files { result[file.path] = file.change }
        return result
    }

    /// "main...origin/main [ahead 1, behind 2]"、"No commits yet on main"、"HEAD (no branch)" を読む
    mutating func parseHeader(_ header: String) {
        var text = header
        if let bracket = text.range(of: " [") {
            let info = text[bracket.upperBound...].dropLast()
            for part in info.split(separator: ",") {
                let words = part.split(separator: " ")
                guard words.count == 2, let count = Int(words[1]) else { continue }
                if words[0] == "ahead" { ahead = count }
                if words[0] == "behind" { behind = count }
            }
            text = String(text[..<bracket.lowerBound])
        }
        for prefix in ["No commits yet on ", "Initial commit on "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        if text.hasPrefix("HEAD (no branch)") {
            branch = nil
            return
        }
        if let dots = text.range(of: "...") {
            branch = String(text[..<dots.lowerBound])
            upstream = String(text[dots.upperBound...])
        } else {
            branch = text
        }
    }
}

/// フォルダの git を操作する。どれも同期で走るので、メインスレッドの外から呼ぶ
public struct GitRepository: Sendable {
    public let root: URL

    public init(root: URL) { self.root = root }

    public struct Failure: Error, LocalizedError, Sendable {
        public var message: String
        public var errorDescription: String? { message }
    }

    /// git を走らせる。資格情報を聞かれて止まらないよう、端末での入力は禁じる
    @discardableResult
    public func run(_ arguments: [String], timeout: TimeInterval = 15) throws -> String {
        var env = Environment.childEnvironment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        guard let result = Shell.runSync("git", arguments, cwd: root.path, timeout: timeout, environment: env) else {
            throw Failure(message: "git was not found")
        }
        if result.timedOut { throw Failure(message: "git \(arguments.first ?? "") timed out") }
        guard result.exitCode == 0 else {
            let text = (result.stderr.isEmpty ? result.stdout : result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure(message: text.isEmpty ? "git \(arguments.first ?? "") failed (\(result.exitCode))" : text)
        }
        return result.stdout
    }

    public func status() -> GitStatus? {
        guard let output = try? run(["status", "--porcelain=v1", "-b", "-z", "-uall"], timeout: 5) else { return nil }
        return GitInfo.parsePorcelain(output)
    }

    /// HEAD にあるファイルの内容。HEAD に無ければ nil
    public func headText(_ path: String) -> String? { try? run(["show", "HEAD:" + path], timeout: 5) }
    /// ステージ（index）にあるファイルの内容。index に無ければ nil
    public func indexText(_ path: String) -> String? { try? run(["show", ":" + path], timeout: 5) }

    public func workingText(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: root.appendingPathComponent(path).path) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// 差分の左右。ステージ済みなら HEAD と index、そうでなければ index と作業ツリーを比べる
    public func diffTexts(for file: GitFileStatus, staged: Bool) -> (old: String, new: String) {
        if staged {
            let old = file.originalPath.flatMap(headText) ?? headText(file.path) ?? ""
            return (old, file.index == "D" ? "" : indexText(file.path) ?? "")
        }
        let old = file.isUntracked ? "" : indexText(file.path) ?? headText(file.path) ?? ""
        return (old, file.worktree == "D" ? "" : workingText(file.path) ?? "")
    }

    public func stage(_ paths: [String]) throws { try run(["add", "-A", "--"] + paths) }
    public func stageAll() throws { try run(["add", "-A"]) }

    public func unstage(_ paths: [String]) throws {
        // まだコミットが 1 つも無いリポジトリでは restore --staged が使えない
        if (try? run(["rev-parse", "--verify", "-q", "HEAD"])) != nil {
            try run(["restore", "--staged", "--"] + paths)
        } else {
            try run(["rm", "-r", "-q", "--cached", "--"] + paths)
        }
    }

    /// 作業ツリーの変更を捨てる。未追跡のファイルは消す
    public func discard(_ file: GitFileStatus) throws {
        if file.isUntracked {
            try FileManager.default.removeItem(at: root.appendingPathComponent(file.path))
        } else if file.index == "A" {
            // 足したばかりのファイルは HEAD に無いので、ステージから外して消す
            try run(["rm", "-f", "-q", "--", file.path])
        } else {
            try run(["restore", "--source=HEAD", "--staged", "--worktree", "--", file.path])
            if let original = file.originalPath {
                try run(["restore", "--source=HEAD", "--staged", "--worktree", "--", original])
            }
        }
    }

    public func commit(message: String) throws { try run(["commit", "-q", "-m", message], timeout: 60) }
    public func push(setUpstream branch: String?) throws {
        if let branch {
            try run(["push", "-u", "origin", branch], timeout: 120)
        } else {
            try run(["push"], timeout: 120)
        }
    }
    public func pull() throws { try run(["pull", "--ff-only"], timeout: 120) }

    public func localBranches() -> [String] {
        let output = (try? run(["branch", "--format=%(refname:short)"], timeout: 5)) ?? ""
        return output.split(separator: "\n").map(String.init)
    }
    public func checkout(_ branch: String) throws { try run(["switch", branch], timeout: 30) }
    public func createBranch(_ branch: String) throws { try run(["switch", "-c", branch], timeout: 30) }
}
