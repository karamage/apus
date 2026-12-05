import Foundation

/// fold は畳んだ変更のない行のまとまり。hidden に畳んだ行数が入る
public enum DiffLineKind: Sendable, Equatable { case same, added, removed, fold }

public struct DiffLine: Sendable, Equatable {
    public var kind: DiffLineKind
    public var text: String
    public var oldNumber: Int?
    public var newNumber: Int?
    public var hidden = 0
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

    /// 変更の前後 context 行だけを残し、それより離れた変わらない行を fold 1 行に畳む
    public static func folded(_ lines: [DiffLine], context: Int = 3) -> [DiffLine] {
        var keep = [Bool](repeating: false, count: lines.count)
        for (index, line) in lines.enumerated() where line.kind != .same {
            for k in max(0, index - context)...min(lines.count - 1, index + context) { keep[k] = true }
        }
        var result: [DiffLine] = []
        var index = 0
        while index < lines.count {
            if keep[index] {
                result.append(lines[index])
                index += 1
                continue
            }
            var end = index
            while end < lines.count, !keep[end] { end += 1 }
            // 1 行だけ畳んでも短くならないので、そのまま見せる
            if end - index == 1 {
                result.append(lines[index])
            } else {
                result.append(DiffLine(kind: .fold, text: "", oldNumber: nil, newNumber: nil, hidden: end - index))
            }
            index = end
        }
        return result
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
