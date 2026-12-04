import Foundation

/// Quick Open とコマンドパレットの並び順を決める。
/// 語の頭・パス区切りの直後・連続一致に点を足し、ファイル名部分の一致を優先する
public struct FuzzyMatch: Sendable, Equatable {
    public var score: Int
    /// 一致した文字の位置（Character 単位ではなく UTF-16 単位）
    public var positions: [Int]
    public init(score: Int, positions: [Int]) {
        self.score = score
        self.positions = positions
    }
}

public enum Fuzzy {
    public static func match(_ query: String, in candidate: String) -> FuzzyMatch? {
        let q = Array(query.lowercased().utf16).filter { $0 != 0x20 }
        if q.isEmpty { return FuzzyMatch(score: 0, positions: []) }
        let original = Array(candidate.utf16)
        let c = Array(candidate.lowercased().utf16)
        guard c.count == original.count else { return nil }

        let fileNameStart = (original.lastIndex(of: 0x2F).map { $0 + 1 }) ?? 0

        // ファイル名部分だけで一致できるならそちらを優先する
        if let inName = greedy(q, c, original, from: fileNameStart) {
            return FuzzyMatch(score: score(inName, original, fileNameStart) + 40, positions: inName)
        }
        guard let anywhere = greedy(q, c, original, from: 0) else { return nil }
        return FuzzyMatch(score: score(anywhere, original, fileNameStart), positions: anywhere)
    }

    /// 前から一致させつつ、語頭に寄せられる文字は語頭を選ぶ
    private static func greedy(_ q: [UInt16], _ c: [UInt16], _ original: [UInt16], from start: Int) -> [Int]? {
        var positions: [Int] = []
        positions.reserveCapacity(q.count)
        var ci = start
        for (qi, qc) in q.enumerated() {
            var found: Int? = nil
            var probe = ci
            while probe < c.count {
                if c[probe] == qc {
                    if found == nil { found = probe }
                    if isBoundary(original, probe) {
                        // 残りの文字がまだ収まるときだけ、先の語頭へ跳ぶ
                        if probe == found || remainingFits(q, qi + 1, c, probe + 1) { found = probe }
                        break
                    }
                    if positions.last.map({ $0 + 1 == probe }) ?? false { break }
                }
                probe += 1
            }
            guard let hit = found else { return nil }
            positions.append(hit)
            ci = hit + 1
        }
        return positions
    }

    private static func remainingFits(_ q: [UInt16], _ from: Int, _ c: [UInt16], _ start: Int) -> Bool {
        var ci = start
        for qi in from..<q.count {
            while ci < c.count, c[ci] != q[qi] { ci += 1 }
            if ci >= c.count { return false }
            ci += 1
        }
        return true
    }

    private static func isBoundary(_ s: [UInt16], _ i: Int) -> Bool {
        if i == 0 { return true }
        let prev = s[i - 1]
        let cur = s[i]
        if prev == 0x2F || prev == 0x5F || prev == 0x2D || prev == 0x2E || prev == 0x20 { return true }
        let prevLower = prev >= 0x61 && prev <= 0x7A
        let curUpper = cur >= 0x41 && cur <= 0x5A
        return prevLower && curUpper
    }

    private static func score(_ positions: [Int], _ s: [UInt16], _ nameStart: Int) -> Int {
        var total = 0
        var previous = -2
        for p in positions {
            total += 1
            if isBoundary(s, p) { total += 8 }
            if p == previous + 1 { total += 5 }
            if p >= nameStart { total += 2 }
            previous = p
        }
        // 短い候補、一致が前に寄った候補を少しだけ上げる
        total -= s.count / 12
        if let first = positions.first { total -= max(0, first - nameStart) / 4 }
        return total
    }

    public static func rank<T>(_ query: String, _ items: [T], limit: Int = 200, key: (T) -> String) -> [(
        item: T, match: FuzzyMatch
    )] {
        var results: [(item: T, match: FuzzyMatch)] = []
        for item in items {
            if let m = match(query, in: key(item)) { results.append((item, m)) }
        }
        results.sort { lhs, rhs in
            if lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
            return key(lhs.item).utf16.count < key(rhs.item).utf16.count
        }
        return Array(results.prefix(limit))
    }
}
