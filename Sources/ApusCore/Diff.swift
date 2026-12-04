import Foundation

public enum DiffLineKind: Sendable, Equatable { case same, added, removed }

public struct DiffLine: Sendable, Equatable {
    public var kind: DiffLineKind
    public var text: String
    public var oldNumber: Int?
    public var newNumber: Int?
}

/// 行単位の Myers 差分。エージェントが書き換えたファイルの確認画面に使う
public enum LineDiff {
    public static func diff(old: String, new: String) -> [DiffLine] {
        let a = old.components(separatedBy: "\n")
        let b = new.components(separatedBy: "\n")
        return diff(a, b)
    }

    public static func diff(_ a: [String], _ b: [String]) -> [DiffLine] {
        // 前後の共通部分は差分計算から外す。エージェントの変更はたいてい局所的なので、これで十分速い
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
            a[a.count - 1 - suffix] == b[b.count - 1 - suffix]
        {
            suffix += 1
        }
        let midA = Array(a[prefix..<(a.count - suffix)])
        let midB = Array(b[prefix..<(b.count - suffix)])

        var lines: [DiffLine] = []
        for i in 0..<prefix {
            lines.append(DiffLine(kind: .same, text: a[i], oldNumber: i + 1, newNumber: i + 1))
        }
        for op in myers(midA, midB) {
            switch op {
            case .same(let i, let j):
                lines.append(DiffLine(kind: .same, text: midA[i], oldNumber: prefix + i + 1, newNumber: prefix + j + 1))
            case .removed(let i):
                lines.append(DiffLine(kind: .removed, text: midA[i], oldNumber: prefix + i + 1, newNumber: nil))
            case .added(let j):
                lines.append(DiffLine(kind: .added, text: midB[j], oldNumber: nil, newNumber: prefix + j + 1))
            }
        }
        for k in 0..<suffix {
            let i = a.count - suffix + k
            let j = b.count - suffix + k
            lines.append(DiffLine(kind: .same, text: a[i], oldNumber: i + 1, newNumber: j + 1))
        }
        return lines
    }

    public static func stats(_ lines: [DiffLine]) -> (added: Int, removed: Int) {
        var added = 0
        var removed = 0
        for line in lines {
            if line.kind == .added { added += 1 }
            if line.kind == .removed { removed += 1 }
        }
        return (added, removed)
    }

    private enum Op { case same(Int, Int), removed(Int), added(Int) }

    private static func myers(_ a: [String], _ b: [String]) -> [Op] {
        let n = a.count
        let m = b.count
        if n == 0 { return (0..<m).map { .added($0) } }
        if m == 0 { return (0..<n).map { .removed($0) } }
        // 巨大な書き換えは差分の質より応答を優先する
        if n * m > 4_000_000 {
            return (0..<n).map { .removed($0) } + (0..<m).map { .added($0) }
        }
        let max = n + m
        let offset = max
        var v = [Int](repeating: 0, count: 2 * max + 2)
        var trace: [[Int]] = []
        outer: for d in 0...max {
            trace.append(v)
            for k in stride(from: -d, through: d, by: 2) {
                var x: Int
                if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) {
                    x = v[offset + k + 1]
                } else {
                    x = v[offset + k - 1] + 1
                }
                var y = x - k
                while x < n, y < m, a[x] == b[y] {
                    x += 1
                    y += 1
                }
                v[offset + k] = x
                if x >= n, y >= m { break outer }
            }
        }
        // 経路を後ろから辿る
        var ops: [Op] = []
        var x = n
        var y = m
        for d in stride(from: trace.count - 1, through: 0, by: -1) {
            let vd = trace[d]
            let k = x - y
            let prevK: Int
            if k == -d || (k != d && vd[offset + k - 1] < vd[offset + k + 1]) {
                prevK = k + 1
            } else {
                prevK = k - 1
            }
            let prevX = vd[offset + prevK]
            let prevY = prevX - prevK
            while x > prevX, y > prevY {
                x -= 1
                y -= 1
                ops.append(.same(x, y))
            }
            if d > 0 {
                if x == prevX {
                    y -= 1
                    ops.append(.added(y))
                } else {
                    x -= 1
                    ops.append(.removed(x))
                }
            }
            x = prevX
            y = prevY
        }
        return ops.reversed()
    }
}

/// エージェント実行前のファイル内容を覚えておき、実行後に何が変わったかを出す
public struct ProjectSnapshot: Sendable {
    public private(set) var contents: [String: Data] = [:]
    public let root: URL

    public static let maxFileSize = 1_000_000
    public static let maxTotalSize = 64_000_000

    public static func capture(_ root: URL) -> ProjectSnapshot {
        var snapshot = ProjectSnapshot(root: root)
        var total = 0
        for relative in ProjectScanner.allFiles(in: root) {
            let url = root.appendingPathComponent(relative)
            guard ProjectScanner.isTextFile(url) else { continue }
            guard let data = try? Data(contentsOf: url), data.count <= maxFileSize else { continue }
            total += data.count
            if total > maxTotalSize { break }
            snapshot.contents[relative] = data
        }
        return snapshot
    }

    public init(root: URL) { self.root = root }

    public struct Change: Sendable, Equatable {
        public enum Kind: Sendable { case modified, added, deleted }
        public var path: String
        public var kind: Kind
        public var before: String
        public var after: String

        public init(path: String, kind: Kind, before: String, after: String) {
            self.path = path
            self.kind = kind
            self.before = before
            self.after = after
        }
    }

    /// touched は claude のツール呼び出しから分かった絶対パス。スナップショットに無い新規ファイルを拾う
    public func changes(touched: Set<String> = []) -> [Change] {
        var result: [Change] = []
        let rootPath = root.standardizedFileURL.path
        var seen = Set<String>()
        for (relative, before) in contents {
            seen.insert(relative)
            let url = root.appendingPathComponent(relative)
            guard let after = try? Data(contentsOf: url) else {
                result.append(Change(path: relative, kind: .deleted, before: String(decoding: before, as: UTF8.self), after: ""))
                continue
            }
            if after != before {
                result.append(
                    Change(
                        path: relative, kind: .modified, before: String(decoding: before, as: UTF8.self),
                        after: String(decoding: after, as: UTF8.self)))
            }
        }
        for absolute in touched {
            let path = URL(fileURLWithPath: absolute).standardizedFileURL.path
            guard path.hasPrefix(rootPath + "/") else { continue }
            let relative = String(path.dropFirst(rootPath.count + 1))
            if seen.contains(relative) { continue }
            seen.insert(relative)
            if let after = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                result.append(Change(path: relative, kind: .added, before: "", after: String(decoding: after, as: UTF8.self)))
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    /// 1 ファイルを実行前の内容に戻す。新規ファイルは消す
    public func revert(_ change: Change) throws {
        let url = root.appendingPathComponent(change.path)
        switch change.kind {
        case .added:
            try FileManager.default.removeItem(at: url)
        case .modified, .deleted:
            guard let data = contents[change.path] else { return }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
    }
}
