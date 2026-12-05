import Foundation

/// 前回と今回のトークン列を比べ、色を塗り直す必要がある範囲を返す。
/// 1 文字の入力ごとに全文の属性を張り替えると、大きいファイルで入力が引っかかる
public enum TokenDiff {
    public static func dirtyRange(
        old: [Token], new: [Token], editedRange: NSRange, delta: Int
    ) -> NSRange {
        var prefix = 0
        let limit = min(old.count, new.count)
        while prefix < limit, old[prefix] == new[prefix], old[prefix].end <= editedRange.location {
            prefix += 1
        }
        var suffix = 0
        while suffix < limit - prefix {
            let a = old[old.count - 1 - suffix]
            let b = new[new.count - 1 - suffix]
            if a.kind != b.kind || a.length != b.length || a.location + delta != b.location { break }
            if b.location < editedRange.location + editedRange.length { break }
            suffix += 1
        }
        var start = editedRange.location
        var end = editedRange.location + editedRange.length
        if prefix < new.count - suffix {
            start = min(start, new[prefix].location)
            end = max(end, new[new.count - 1 - suffix].end)
        }
        // 前回の位置で塗られていた分も、今回は別の色かもしれない
        if prefix < old.count - suffix {
            start = min(start, old[prefix].location)
            let oldEnd = old[old.count - 1 - suffix].end + delta
            end = max(end, oldEnd)
        }
        start = max(0, start)
        return NSRange(location: start, length: max(0, end - start))
    }
}
