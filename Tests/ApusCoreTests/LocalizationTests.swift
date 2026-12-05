import Foundation
import Testing
@testable import ApusCore

@Test func languageFollowsOverrideThenPreferredLanguages() {
    #expect(Language.resolve(override: "ja", preferred: ["en-US"]) == .japanese)
    #expect(Language.resolve(override: "EN", preferred: ["ja-JP"]) == .english)
    // 知らない上書き値は無視して OS の設定に従う
    #expect(Language.resolve(override: "fr", preferred: ["ja-JP"]) == .japanese)
    #expect(Language.resolve(override: nil, preferred: ["fr-FR", "ja-JP", "en-US"]) == .japanese)
    #expect(Language.resolve(override: nil, preferred: ["de-DE"]) == .english)
    #expect(Language.resolve(override: nil, preferred: []) == .english)
}

@Test func translationFillsPlaceholdersInTranslatedOrder() {
    #expect(Language.english.translate("Save") == "Save")
    #expect(Language.japanese.translate("Save") == "保存")
    // 訳が無いキーは英語のまま
    #expect(Language.japanese.translate("No such key") == "No such key")
    let en = Language.fill(Language.english.translate("Ln {0}, Col {1}"), [3, 7])
    let ja = Language.fill(Language.japanese.translate("Ln {0}, Col {1}"), [3, 7])
    #expect(en == "Ln 3, Col 7")
    #expect(ja == "3 行, 7 列")
}

/// ソースに書かれた L("...") のキーを集める。Swift のエスケープ（\n \" \\）は戻す
private func keysUsedInSources() throws -> Set<String> {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
    let pattern = try NSRegularExpression(pattern: #"(?<![A-Za-z0-9_.])L\("((?:[^"\\]|\\.)*)""#)
    var keys = Set<String>()
    let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
    for case let url as URL in files where url.pathExtension == "swift" {
        let text = try String(contentsOf: url, encoding: .utf8)
        let ns = text as NSString
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: match.range(at: 1))
            #expect(!raw.contains("\\("), "L のキーに補間は使えない。{0} と引数で書く: \(raw)")
            keys.insert(raw.replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\"))
        }
    }
    return keys
}

@Test func everyKeyHasAJapaneseTranslation() throws {
    let used = try keysUsedInSources()
    #expect(used.count > 100)
    let missing = used.subtracting(Language.japaneseTable.keys).sorted()
    #expect(missing.isEmpty, "Japanese.swift に訳がない: \(missing)")
    let unused = Set(Language.japaneseTable.keys).subtracting(used).sorted()
    #expect(unused.isEmpty, "どこからも使われていない訳: \(unused)")
}
