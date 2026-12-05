import Foundation

/// UI の表示言語。英語と日本語の二つだけを持つ。
/// 呼び出し側には英語の文言だけを書き（`L("Save")`）、日本語訳は Japanese.swift の表に置く
public enum Language: String, CaseIterable, Sendable {
    case english = "en"
    case japanese = "ja"

    /// UserDefaults に保存する上書き設定のキー。値がなければ OS の言語設定に従う
    public static let defaultsKey = "ApusLanguage"

    /// 上書き設定（環境変数 APUS_LANG → UserDefaults）と OS の優先言語から表示言語を決める
    public static func resolve(override: String?, preferred: [String]) -> Language {
        if let override, let language = Language(rawValue: override.lowercased()) {
            return language
        }
        // 優先言語のうち、対応している最初の言語を使う。どれもなければ英語
        for tag in preferred {
            let lower = tag.lowercased()
            if lower.hasPrefix("ja") { return .japanese }
            if lower.hasPrefix("en") { return .english }
        }
        return .english
    }

    /// 起動時に一度だけ決める。切り替えは再起動で反映する
    public static let current: Language = {
        let override = ProcessInfo.processInfo.environment["APUS_LANG"]
            ?? UserDefaults.standard.string(forKey: defaultsKey)
        return resolve(override: override, preferred: Locale.preferredLanguages)
    }()

    /// 英語のキーをこの言語の文言にする。訳が無ければ英語のまま
    public func translate(_ key: String) -> String {
        switch self {
        case .english: return key
        case .japanese: return Self.japaneseTable[key] ?? key
        }
    }

    /// 訳文の中の {0} {1} … を引数で置き換える
    static func fill(_ template: String, _ args: [Any]) -> String {
        var text = template
        for (index, arg) in args.enumerated() {
            text = text.replacingOccurrences(of: "{\(index)}", with: "\(arg)")
        }
        return text
    }
}

/// 英語の文言をキーに、表示言語の文言を返す。{0} {1} … は args で埋める
///   L("Save")                   → "保存"
///   L("Read {0}", file)         → "main.swift を読む"
public func L(_ key: String, _ args: Any...) -> String {
    Language.fill(Language.current.translate(key), args)
}
