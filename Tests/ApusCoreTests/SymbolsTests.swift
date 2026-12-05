import Foundation
import Testing
@testable import ApusCore

@Test func extractsSwiftSymbolsAndEnclosingBreadcrumbs() {
    let source = """
    import Foundation

    // struct FakeComment {}
    struct TaskItem: Sendable {
        let id: UUID
        var title: String

        init(_ title: String, due: Date? = nil) {
            self.id = UUID()
            self.title = title
        }
    }

    enum Change {
        case add(TaskItem)
        case remove(UUID)
    }

    extension TaskItem {
        func describe(verbose: Bool) -> String {
            let localVar = "struct FakeInString {}"
            return localVar
        }
    }
    """

    let symbols = SwiftSymbols.extract(from: source)
    let names = symbols.map(\.name)
    #expect(names.contains("TaskItem"))
    #expect(names.contains("id"))
    #expect(names.contains("title"))
    #expect(names.contains("init(_:due:)"))
    #expect(names.contains("Change"))
    #expect(names.contains("add"))
    #expect(names.contains("remove"))
    #expect(names.contains("describe(verbose:)"))
    #expect(!names.contains("FakeComment"))
    #expect(!names.contains("FakeInString"))
    #expect(!names.contains("localVar"))

    let describeSym = symbols.first { $0.name == "describe(verbose:)" }
    #expect(describeSym?.container == "TaskItem")

    // init の中の行（行インデックス 8）のパンくずは [TaskItem, init(_:due:)]
    let breadcrumb = SwiftSymbols.enclosing(atLine: 8, in: symbols).map(\.name)
    #expect(breadcrumb == ["TaskItem", "init(_:due:)"])
}

@Test func bracketMatcherFindsPairsAndIgnoresStrings() {
    let code = #"func f() { let s = ")"; return (1 + 2) }"#
    // 最初の '{' はインデックス 9、最後の '}' は末尾
    let openBrace = (code as NSString).range(of: "{").location
    let closeBrace = (code as NSString).range(of: "}", options: .backwards).location
    let matched = BracketMatcher.findMatch(in: code, at: openBrace + 1)
    #expect(matched?.open == openBrace)
    #expect(matched?.close == closeBrace)

    let fromClose = BracketMatcher.findMatch(in: code, at: closeBrace + 1)
    #expect(fromClose?.open == openBrace)
    #expect(fromClose?.close == closeBrace)

    // 括弧のない位置では nil
    #expect(BracketMatcher.findMatch(in: code, at: 2) == nil)
}
