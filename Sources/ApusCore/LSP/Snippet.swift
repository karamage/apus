import Foundation

/// LSP の snippet（`foo(${1:x}, ${2:y})`）をプレーンテキストに直し、タブ移動できるプレースホルダ範囲も返す
public enum Snippet {
    public struct Expanded: Sendable, Equatable {
        public var text: String
        public var cursor: Int?
        /// タブストップ順（1, 2, ..., 0）の UTF-16 範囲
        public var placeholders: [Range<Int>]

        public init(text: String, cursor: Int?, placeholders: [Range<Int>]) {
            self.text = text
            self.cursor = cursor
            self.placeholders = placeholders
        }
    }

    public static func expand(_ snippet: String) -> (text: String, cursor: Int?) {
        let detailed = expandDetailed(snippet)
        return (detailed.text, detailed.cursor)
    }

    public static func expandDetailed(_ snippet: String) -> Expanded {
        var output: [UInt16] = []
        var stops: [(index: Int, range: Range<Int>)] = []
        let chars = Array(snippet.utf16)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == 0x5C, i + 1 < chars.count {  // \$ や \} のエスケープ
                output.append(chars[i + 1])
                i += 2
                continue
            }
            if c == 0x24, i + 1 < chars.count {  // $
                if chars[i + 1] == 0x7B {  // ${n:placeholder}
                    var j = i + 2
                    let numStart = j
                    while j < chars.count, chars[j] >= 0x30, chars[j] <= 0x39 { j += 1 }
                    let tabIndex = parseInt(chars, numStart..<j) ?? 0
                    if j < chars.count, chars[j] == 0x3A {
                        let startOffset = output.count
                        j += 1
                        var depth = 1
                        while j < chars.count {
                            if chars[j] == 0x7B { depth += 1 }
                            if chars[j] == 0x7D {
                                depth -= 1
                                if depth == 0 { break }
                            }
                            output.append(chars[j])
                            j += 1
                        }
                        stops.append((tabIndex, startOffset..<output.count))
                        i = j + 1
                        continue
                    } else if j < chars.count, chars[j] == 0x7D {
                        stops.append((tabIndex, output.count..<output.count))
                        i = j + 1
                        continue
                    }
                } else if chars[i + 1] >= 0x30, chars[i + 1] <= 0x39 {  // $1, $0
                    let numStart = i + 1
                    var j = numStart
                    while j < chars.count, chars[j] >= 0x30, chars[j] <= 0x39 { j += 1 }
                    let tabIndex = parseInt(chars, numStart..<j) ?? 0
                    stops.append((tabIndex, output.count..<output.count))
                    i = j
                    continue
                }
            }
            output.append(c)
            i += 1
        }
        // 1, 2, 3... の順、最後に 0 を置く（LSP 仕様準拠）
        let ordered = stops.sorted { lhs, rhs in
            let l = lhs.index == 0 ? Int.max : lhs.index
            let r = rhs.index == 0 ? Int.max : rhs.index
            if l != r { return l < r }
            return lhs.range.lowerBound < rhs.range.lowerBound
        }.map(\.range)
        let firstCursor = stops.first?.range.lowerBound
        return Expanded(
            text: String(utf16CodeUnits: output, count: output.count),
            cursor: ordered.first?.lowerBound ?? firstCursor,
            placeholders: ordered
        )
    }

    private static func parseInt(_ chars: [UInt16], _ range: Range<Int>) -> Int? {
        guard !range.isEmpty else { return nil }
        var value = 0
        for idx in range { value = value * 10 + Int(chars[idx] - 0x30) }
        return value
    }
}
