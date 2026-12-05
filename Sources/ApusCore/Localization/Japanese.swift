// 日本語訳。キーは画面に出す英語の文言そのもの。
// {0} {1} … は L(_:_:) に渡した引数の位置。日本語の語順に合わせて並べ替えてよい。
// ここに無いキーは英語のまま表示される。LocalizationTests が訳し漏れを見つける

extension Language {
    static let japaneseTable: [String: String] = [
        // Apus/Sidebar/SidebarView.swift
        "Files": "ファイル",

        // Apus/App/AppDelegate.swift
        "About Apus": "Apus について",
        "Hide Apus": "Apus を隠す",
        "Hide Others": "ほかを隠す",
        "Show All": "すべてを表示",
        "Quit Apus": "Apus を終了",
        "File": "ファイル",
        "New Window": "新規ウインドウ",
        "New Swift Package…": "新規 Swift パッケージ…",
        "Open Folder…": "フォルダを開く…",
        "Go to File…": "ファイルへ移動…",
        "Save": "保存",
        "Save All": "すべてを保存",
        "Close Tab": "タブを閉じる",
        "Close Window": "ウインドウを閉じる",
        "Reveal in Finder": "Finder に表示",
        "Open in Terminal": "ターミナルで開く",
        "Edit": "編集",
        "Undo": "取り消す",
        "Redo": "やり直す",
        "Cut": "カット",
        "Copy": "コピー",
        "Paste": "ペースト",
        "Select All": "すべてを選択",
        "Find…": "検索…",
        "Find and Replace…": "検索と置換…",
        "Find Next": "次を検索",
        "Find Previous": "前を検索",
        "Use Selection for Find": "選択部分で検索",
        "Toggle Comment": "コメントの切り替え",
        "Indent": "インデント",
        "Vim Mode": "Vim モード",
        "Outdent": "インデント解除",
        "View": "表示",
        "Command Palette…": "コマンドパレット…",
        "Output": "出力",
        "Bigger Text": "文字を大きく",
        "Smaller Text": "文字を小さく",
        "Actual Size": "実際のサイズ",
        "Enter Full Screen": "フルスクリーンにする",
        "Code": "コード",
        "Go to Definition": "定義へ移動",
        "Rewrite with Claude…": "Claude で書き換え…",
        "Product": "プロダクト",
        "Build": "ビルド",
        "Run": "実行",
        "Test": "テスト",
        "Clean": "クリーン",
        "Stop": "停止",
        "Ask Claude": "Claude に聞く",
        "New Conversation": "新しい会話",
        "Rewrite Selection…": "選択範囲を書き換え…",
        "Review Changes": "変更をレビュー",
        "Window": "ウインドウ",
        "Minimize": "しまう",
        "Zoom": "拡大／縮小",
        "Language": "言語",
        "System Default": "システムの設定に従う",

        // Apus/Overlays/WelcomeView.swift
        "Swift, without the weight.": "Swift を、軽やかに。",
        "Recent": "最近使ったフォルダ",
        "Folders you open appear here.": "開いたフォルダがここに表示されます。",
        "Open {0}": "{0} を開く",

        // Apus/Overlays/CommandPalette.swift
        "Go to file   ( > for commands, : for line )": "ファイルへ移動   ( > でコマンド、: で行番号 )",
        "Run a command": "コマンドを実行",
        "Go to line {0}": "{0} 行目へ移動",
        "Type a line number": "行番号を入力",

        // Apus/Overlays/InlinePrompt.swift
        "Tell Claude how to change the selection": "選択範囲をどう変えるか Claude に伝える",
        "⏎ rewrite   esc cancel": "⏎ 書き換え   esc キャンセル",
        "Rewriting…   esc cancel": "書き換え中…   esc キャンセル",

        // Apus/Overlays/ChangeReview.swift
        "Changes by Claude": "Claude による変更",
        "Revert file": "このファイルを元に戻す",
        "Revert all": "すべて元に戻す",
        "Open file": "ファイルを開く",
        "Keep all": "すべて残す",
        "1 file": "1 ファイル",
        "{0} files": "{0} ファイル",

        // Apus/Agent/AgentPanel.swift
        "New conversation": "新しい会話",
        "Default": "デフォルト",
        "Default model": "デフォルトモデル",
        "Ask about this project…": "このプロジェクトについて質問…",
        "Describe a change…": "変更内容を説明…",
        "The claude command was not found. Install Claude Code (https://claude.com/claude-code), then reopen Apus.": "claude コマンドが見つかりません。Claude Code (https://claude.com/claude-code) をインストールしてから Apus を開き直してください。",
        "Thinking…\n": "考えています…\n",
        "Claude is thinking…": "Claude が考えています…",
        "Claude is writing…": "Claude が書いています…",
        "1 turn, resumable": "1 ターン・再開可能",
        "{0} turns, resumable": "{0} ターン・再開可能",

        // Apus/Agent/ChangesBar.swift
        "Review changes (⇧⌘D)": "変更をレビュー (⇧⌘D)",
        "1 file changed": "1 ファイル変更",
        "{0} files changed": "{0} ファイル変更",
        "Review": "レビュー",

        // Apus/Agent/ComposerView.swift
        "Ask: Claude only reads. Edit: Claude may change files in this project and run swift build/test.": "質問: Claude は読むだけです。編集: Claude はこのプロジェクトのファイルを変更し、swift build/test を実行できます。",
        "Ask": "質問",
        "⏎ send   ⇧⏎ new line": "⏎ 送信   ⇧⏎ 改行",
        "⌘. stop": "⌘. 停止",
        "Message Claude": "Claude へのメッセージ",
        "Send (⏎)": "送信 (⏎)",

        // Apus/Agent/AgentEmptyState.swift
        "Explain how this project is structured": "このプロジェクトの構成を説明して",
        "Find and fix the build errors": "ビルドエラーを見つけて直して",
        "Write tests for the open file": "開いているファイルのテストを書いて",
        "Refactor the selection to use async/await": "選択範囲を async/await を使うようにリファクタリングして",
        "Claude reads your project, edits files, and runs swift build. Every change lands here as a diff you can keep or revert.": "Claude はプロジェクトを読み、ファイルを編集し、swift build を実行します。変更はすべて差分としてここに届き、残すか元に戻すかを選べます。",

        // Apus/Window/MainWindowController.swift
        "Run (⌘R)": "実行 (⌘R)",
        "Build (⌘B)": "ビルド (⌘B)",
        "Test (⌘U)": "テスト (⌘U)",
        "Files (⌘0)": "ファイル (⌘0)",
        "Output (⌘J)": "出力 (⌘J)",

        // Apus/Window/MainWindowController+Build.swift
        "Nothing to {0} here. Open a Swift package, or a .swift file to run it as a script.": "ここには{1}できるものがありません。Swift パッケージか、スクリプトとして実行する .swift ファイルを開いてください。",
        "This is an Xcode project. Building it needs Xcode.app installed (Apus never opens it).": "これは Xcode プロジェクトです。ビルドには Xcode.app のインストールが必要です（Apus が Xcode を開くことはありません）。",
        "Swift packages and scripts build with the Command Line Tools alone.": "Swift パッケージとスクリプトは Command Line Tools だけでビルドできます。",
        "Run on iOS Simulator ({0})": "iOS シミュレータで実行 ({0})",
        "Could not start {0}: {1}": "{0} を起動できませんでした: {1}",
        "Fix with Claude": "Claude で修正",
        "Clean and rebuild": "クリーンして再ビルド",
        "The build folder was made at a different path. Clean and rebuild fixes this.\n": "ビルドフォルダが別のパスで作られています。クリーンして再ビルドすると直ります。\n",
        "Hide output (⌘J)": "出力を隠す (⌘J)",
        "The build failed with these errors. Fix them, then run the build again to confirm.\n\n{0}": "ビルドが次のエラーで失敗しました。修正してから、もう一度ビルドして確認してください。\n\n{0}",
        "Building…": "ビルド中…",
        "Running…": "実行中…",
        "Testing…": "テスト中…",
        "Cleaning…": "クリーン中…",

        // Apus/Window/MainWindowController+Workspace.swift
        "Ln {0}, Col {1}": "{0} 行, {1} 列",
        "  ({0} selected)": "  ({0} 文字選択)",
        "Save changes before closing?": "閉じる前に変更を保存しますか？",
        "Some files in {0} have unsaved changes.": "{0} に未保存の変更があるファイルがあります。",
        "Cancel": "キャンセル",
        "Don’t Save": "保存しない",

        // Apus/Window/MainWindowController+Claude.swift
        "Claude could not rewrite the selection.": "Claude は選択範囲を書き換えられませんでした。",
        "The code changed while Claude was working; nothing was replaced.": "Claude の作業中にコードが変わったため、置き換えませんでした。",

        // Apus/Window/MainWindowController+Welcome.swift
        "not found": "見つかりません",
        "found, used for iOS targets": "あり（iOS ターゲットに使用）",
        "not needed": "不要",
        "Open": "開く",
        "Choose a Swift package, an Xcode project folder, or any folder of Swift files.": "Swift パッケージ、Xcode プロジェクトのフォルダ、または Swift ファイルのあるフォルダを選んでください。",
        "New Swift Package": "新規 Swift パッケージ",
        "Create": "作成",
        "Apus runs swift package init in a new folder with this name.": "この名前の新しいフォルダで swift package init を実行します。",
        "swift package init failed": "swift package init に失敗しました",
        "The swift command was not found.": "swift コマンドが見つかりません。",

        // Apus/Chrome/StatusBar.swift
        "no language server": "言語サーバーなし",

        // Apus/Editor/EmptyEditorView.swift
        "Command palette": "コマンドパレット",

        // Apus/Editor/EditorView.swift
        "Save changes to {0}?": "{0} の変更を保存しますか？",
        "Your changes will be lost if you close without saving.": "保存せずに閉じると変更は失われます。",

        // Apus/Console/ConsoleView.swift
        "Succeeded in {0} with 1 warning": "{0} で成功（警告 1 件）",
        "Succeeded in {0} with {1} warnings": "{0} で成功（警告 {1} 件）",
        "Succeeded in {0}": "{0} で成功",
        "Stopped": "停止しました",
        "Failed with 1 error in {0}": "{0} で失敗（エラー 1 件）",
        "Failed with {0} errors in {1}": "{1} で失敗（エラー {0} 件）",
        "Exited with code {0} after {1}": "{1} 後に終了コード {0} で終了",

        // ApusCore/Claude/ToolSummary.swift
        "Read {0}": "{0} を読む",
        "Read": "読む",
        "Edit {0}": "{0} を編集",
        "Write {0}": "{0} を書き込む",
        "Write": "書き込む",
        "Search “{0}”": "“{0}” を検索",
        "Find {0}": "{0} を探す",
        "Fetch {0}": "{0} を取得",
        "Search web “{0}”": "Web で “{0}” を検索",
        "subtask": "サブタスク",
        "Delegate: {0}": "委任: {0}",
        "Update plan": "計画を更新",

        // ApusCore/Claude/ClaudeRun.swift
        "Stopped.": "停止しました。",
        "claude exited with code {0}.": "claude が終了コード {0} で終了しました。",
        "Could not start claude: {0}": "claude を起動できませんでした: {0}",

        // ApusCore/Project/ProjectScanner.swift
        "Swift Package": "Swift パッケージ",
        "Xcode Project": "Xcode プロジェクト",
        "Xcode Workspace": "Xcode ワークスペース",
        "Folder": "フォルダ",

        // Apus/Editor/EditorView+Vim.swift
        "No write since last change (add ! to override)": "変更が保存されていません（! を付けると破棄して閉じます）",

        // ApusCore/Vim/VimEngine.swift
        "No previous search": "前回の検索がありません",
        "Pattern not found: {0}": "パターンが見つかりません: {0}",
        "Not an editor command: {0}": "エディタのコマンドではありません: {0}",
        "{0} substitutions": "{0} か所を置換しました",

        // Apus/Overlays/SourceControl.swift, Apus/Window/MainWindowController+Git.swift
        "Source Control": "ソース管理",
        "Show Changes": "変更を表示",
        "Compare with HEAD": "HEAD と比較",
        "Pull": "Pull",
        "Push": "Push",
        "Pulling…": "Pull しています…",
        "Pushing…": "Push しています…",
        "Close (Esc)": "閉じる (Esc)",
        "Commit message": "コミットメッセージ",
        "Commit": "コミット",
        "Commit All": "すべてコミット",
        "Committing…": "コミットしています…",
        "Committed.": "コミットしました。",
        "Write a commit message first.": "先にコミットメッセージを書いてください。",
        "Stage": "ステージ",
        "Unstage": "ステージを外す",
        "Discard": "破棄",
        "Delete": "削除",
        "Full file": "ファイル全体",
        "Changes only": "変更部分だけ",
        "Show the whole file instead of only the changed parts": "変更部分だけでなくファイル全体を表示",
        "detached HEAD": "detached HEAD",
        "No changes": "変更なし",
        "1 changed file": "1 ファイルを変更",
        "{0} changed files": "{0} ファイルを変更",
        "Binary file": "バイナリファイル",
        "Delete {0}?": "{0} を削除しますか？",
        "Discard changes to {0}?": "{0} の変更を破棄しますか？",
        "This cannot be undone.": "この操作は取り消せません。",
        "New Branch…": "新しいブランチ…",
        "New Branch": "新しいブランチ",
        "Create a branch from the current commit and switch to it.": "今のコミットからブランチを作り、そこへ切り替えます。",
        "Switching to {0}…": "{0} に切り替えています…",
        "Staged Changes": "ステージ済みの変更",
        "Changes": "変更",
        "Nothing to commit. The working tree is clean.": "コミットするものはありません。作業ツリーはきれいです。",
        "Git failed": "Git の操作に失敗しました",
        "{0} has no changes since HEAD": "{0} は HEAD から変わっていません",

        // Apus/Overlays/DiffTextView.swift
        "{0} unchanged lines": "変更のない {0} 行",
    ]
}
