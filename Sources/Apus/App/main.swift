import AppKit
import ApusCore

// `Apus --lsp-check <フォルダ> <ファイル> [行:列]`: 言語サーバだけを起動して診断と補完（と定義元）を表示する。環境の切り分け用
if CommandLine.arguments.count >= 4, CommandLine.arguments[1] == "--lsp-check" {
    LSPCheck.run(root: CommandLine.arguments[2], file: CommandLine.arguments[3],
        definitionAt: CommandLine.arguments.count >= 5 ? CommandLine.arguments[4] : nil)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
