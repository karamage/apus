import Foundation
import Testing
@testable import ApusCore

private func kinds(_ source: String) -> [(String, TokenKind)] {
    let ns = source as NSString
    return SwiftLexer().tokenize(source).map { (ns.substring(with: NSRange(location: $0.location, length: $0.length)), $0.kind) }
}

private func kind(of word: String, in source: String) -> TokenKind? {
    kinds(source).first { $0.0 == word }?.1
}

@Test func keywordsAndDeclarations() {
    let source = "public struct Bird: Flyer { func glide() async throws -> Int { return 1 } }"
    #expect(kind(of: "public", in: source) == .keyword)
    #expect(kind(of: "struct", in: source) == .declarationKeyword)
    #expect(kind(of: "Bird", in: source) == .declarationName)
    #expect(kind(of: "Flyer", in: source) == .typeName)
    #expect(kind(of: "glide", in: source) == .declarationName)
    #expect(kind(of: "1", in: source) == .number)
}

@Test func functionCallsAndProperties() {
    let source = "view.layer.addSublayer(other)"
    #expect(kind(of: "layer", in: source) == .property)
    #expect(kind(of: "addSublayer", in: source) == .function)
    #expect(kind(of: "view", in: source) == .plain)
}

@Test func stringInterpolationIsCode() {
    let source = #"let s = "a \(count + 1) b""#
    let tokens = kinds(source)
    #expect(tokens.contains { $0.0 == #""a "# && $0.1 == .string })
    #expect(tokens.contains { $0.0 == #"\("# && $0.1 == .stringInterpolation })
    #expect(tokens.contains { $0.0 == "count" && $0.1 == .plain })
    #expect(tokens.contains { $0.0 == "1" && $0.1 == .number })
    #expect(tokens.contains { $0.0 == #" b""# && $0.1 == .string })
}

@Test func nestedInterpolationParentheses() {
    let source = #""\(f(g(1)))" + x"#
    let tokens = kinds(source)
    #expect(tokens.contains { $0.0 == "f" && $0.1 == .function })
    #expect(tokens.last?.0 == "x")
}

@Test func multilineAndRawStrings() {
    let source = "let a = \"\"\"\nline \"quoted\"\n\"\"\"\nlet b = #\"raw \\(not) \"inner\"\"#\nlet c = 2"
    let tokens = kinds(source)
    #expect(tokens.contains { $0.0 == "\"\"\"\nline \"quoted\"\n\"\"\"" && $0.1 == .string })
    #expect(tokens.contains { $0.0 == "#\"raw \\(not) \"inner\"\"#" && $0.1 == .string })
    #expect(kind(of: "2", in: source) == .number)
}

@Test func nestedBlockCommentsAndDocComments() {
    let source = "/* a /* b */ c */ let x = 1 /// doc\n// plain"
    let tokens = kinds(source)
    #expect(tokens.first?.0 == "/* a /* b */ c */")
    #expect(tokens.first?.1 == .comment)
    #expect(tokens.contains { $0.0 == "/// doc" && $0.1 == .docComment })
    #expect(tokens.contains { $0.0 == "// plain" && $0.1 == .comment })
}

@Test func attributesDirectivesLiterals() {
    let source = "@MainActor final class A { #if DEBUG\n let v = self.x ?? nil\n #endif }"
    #expect(kind(of: "@MainActor", in: source) == .attribute)
    #expect(kind(of: "#if", in: source) == .directive)
    #expect(kind(of: "self", in: source) == .literal)
    #expect(kind(of: "nil", in: source) == .literal)
    #expect(kind(of: "??", in: source) == .operator)
}

@Test func numbers() {
    for literal in ["0xFF_FF", "1_000", "3.14", "1e10", "2.5E-3", "0b1010"] {
        #expect(kind(of: literal, in: "let n = \(literal)") == .number, "\(literal)")
    }
}

@Test func unterminatedStringStopsAtLineEnd() {
    let source = "let a = \"oops\nlet b = 1"
    #expect(kind(of: "let", in: source) == .declarationKeyword)
    #expect(kinds(source).filter { $0.0 == "let" }.count == 2)
}

@Test func tokenDiffLimitsRepaint() {
    let lexer = SwiftLexer()
    let before = "let a = 1\nlet b = 2\nlet c = 3\n"
    let after = "let a = 1\nlet bb = 2\nlet c = 3\n"
    let old = lexer.tokenize(before)
    let new = lexer.tokenize(after)
    let range = TokenDiff.dirtyRange(old: old, new: new, editedRange: NSRange(location: 15, length: 1), delta: 1)
    #expect(range.location >= 10)
    #expect(range.location + range.length <= 21)
}

@Test func tokenDiffOpeningCommentRepaintsRest() {
    let lexer = SwiftLexer()
    let before = "let a = 1\nlet b = 2\n"
    let after = "/*let a = 1\nlet b = 2\n"
    let range = TokenDiff.dirtyRange(
        old: lexer.tokenize(before), new: lexer.tokenize(after), editedRange: NSRange(location: 0, length: 2), delta: 2)
    #expect(range.location == 0)
    #expect(range.length >= (after as NSString).length - 1)
}

@Test func lexerIsFast() {
    let line = "    func render(_ items: [Item]) -> String { return items.map { \"\\($0.name): \\($0.value)\" }.joined() } // note\n"
    let source = String(repeating: line, count: 10_000)
    let chars = Array(source.utf16)
    let start = Date()
    let tokens = SwiftLexer().tokenize(chars)
    let elapsed = Date().timeIntervalSince(start)
    #expect(tokens.count > 100_000)
    // デバッグビルドでも 1 万行が 1 秒以内に収まること（リリースでは数十 ms）
    #expect(elapsed < 1.0)
}
