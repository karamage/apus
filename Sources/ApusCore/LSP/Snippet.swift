import Foundation

/// LSP の snippet（`foo(${1:x}, ${2:y})`）をプレーンテキストに直す
public enum Snippet {
    public static func expand(_ snippet: String) -> (text: String, cursor: Int?) {
        var output: [UInt16] = []
        var cursor: Int? = nil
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
                    while j < chars.count, chars[j] >= 0x30, chars[j] <= 0x39 { j += 1 }
                    if j < chars.count, chars[j] == 0x3A {
                        if cursor == nil { cursor = output.count }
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
                        i = j + 1
                        continue
                    } else if j < chars.count, chars[j] == 0x7D {
                        if cursor == nil { cursor = output.count }
                        i = j + 1
                        continue
                    }
                } else if chars[i + 1] >= 0x30, chars[i + 1] <= 0x39 {  // $1, $0
                    if cursor == nil { cursor = output.count }
                    var j = i + 1
                    while j < chars.count, chars[j] >= 0x30, chars[j] <= 0x39 { j += 1 }
                    i = j
                    continue
                }
            }
            output.append(c)
            i += 1
        }
        return (String(utf16CodeUnits: output, count: output.count), cursor)
    }
}
