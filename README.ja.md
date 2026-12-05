<p align="center"><img src="docs/media/icon.png" width="128" height="128" alt="Apus のアイコン。夜明けの地平線の上を飛ぶアマツバメ"></p>

<h1 align="center">Apus — Xcode なしで使える軽量な Swift IDE（macOS）</h1>

<p align="center"><em>Swift, without the weight.</em></p>

<p align="center">
  <a href="https://github.com/karamage/apus/actions/workflows/ci.yml"><img src="https://github.com/karamage/apus/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-f4c77d" alt="MIT ライセンス"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-121a2b?logo=apple&logoColor=white" alt="macOS 14 以降">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/app%20size-1.8%20MB-7bd8b0" alt="アプリサイズ 1.8 MB">
  <img src="https://img.shields.io/badge/dependencies-0-7bd8b0" alt="依存ライブラリなし">
  <img src="https://img.shields.io/badge/Xcode-not%20required-8db4ff" alt="Xcode 不要">
  <a href="https://claude.com/claude-code"><img src="https://img.shields.io/badge/Claude%20Code-built%20in-d97757" alt="Claude Code 内蔵"></a>
</p>

<p align="center">Command Line Tools だけで動く、macOS ネイティブの Swift エディタです。Xcode は要りません。sourcekit-lsp による補完、SwiftPM のビルド・実行・テスト、AI コーディングエージェントとしての Claude Code を備えています。<br>
<a href="https://github.com/karamage/apus/releases/latest/download/Apus.dmg"><strong>ダウンロード</strong></a> · <a href="https://karamage.github.io/apus/ja/"><strong>Web サイト</strong></a> · <a href="#インストール">インストール</a> · <a href="#よくある質問">よくある質問</a> · <a href="README.md">English</a></p>

![コードの隣に Claude パネルを開いた、macOS 向け Swift エディタ Apus](docs/media/agent.jpg)

名前はヨーロッパアマツバメの学名 *Apus apus* から取りました。ほとんど地上に降りずに飛び続ける鳥です。Apus は一瞬で起動し、プロジェクトを開いた状態でもメモリは 50 MB ほどです。隣で Claude が作業している間も、手元の作業を邪魔しません。

## 目次

- [なぜ Apus か](#なぜ-apus-か)
- [機能](#機能)
- [「Xcode なし」の範囲](#xcode-なしの範囲)
- [インストール](#インストール)
- [キーボードショートカット](#キーボードショートカット)
- [Claude の動かし方](#claude-の動かし方)
- [よくある質問](#よくある質問)
- [困ったとき](#困ったとき)
- [開発](#開発)
- [コントリビュート](#コントリビュート)

## なぜ Apus か

Xcode は数 GB あり、macOS が新しくなるたびに更新が要ります。書いているのが Swift パッケージやコマンドラインツール、サーバーだけでも同じです。一方、Apple が無料で配っている Command Line Tools には、Swift コンパイラ、SwiftPM、`sourcekit-lsp` がすでに入っています。Apus はその上で動くエディタです。

| | |
|---|---|
| アプリの大きさ | **1.8 MB**（実行ファイルは 853 KB） |
| メモリ（プロジェクトを開いた状態） | **約 50 MB**（sourcekit-lsp は別プロセスで、さらに約 10 MB） |
| 依存ライブラリ | **なし**。Swift と AppKit、Mac に最初から入っている道具だけ |
| UI | AppKit と Core Animation。Electron も Web ビューも SwiftUI も使っていません |

Apple シリコン、macOS 26 でリリースビルドを測った値です。実行ファイルが 2 MB を超えると CI が落ちるようにしてあります。

## 機能

### Swift エディタ
- 手書きの Swift 字句解析器で色分けし、変えた部分だけを塗り直します。自分で宣言した名前だけが金色になるので、ファイルの骨格がひと目で読めます。
- 自動インデント、括弧と引用符の補完、コメントの切り替え、インデントの増減、検索と置換。
- タブ、git の状態で色が変わるファイル一覧、ブランチ・問題数・カーソル位置・現在のメモリ使用量を出すステータスバー。

### コードの理解（sourcekit-lsp）
- あいまい検索で絞り込める補完。打つそばから出るほか、⌃Space でも呼べます。
- 打ちながらエラーと警告を表示します。行末と行番号の横に出ます。
- ⌘クリックか ⌃⌘D で定義へ移動。

![Apus で sourcekit-lsp による Swift の補完候補を表示している](docs/media/complete.jpg)

### ビルド、実行、テスト
- Swift パッケージは `swift build`、`swift run`、`swift test`、スクリプトは `swift file.swift` で動かします。
- コンパイラのエラーは、クリックで該当行へ飛べるリンクと、エディタ内の印になります。
- Xcode が入っていれば、`.xcodeproj` と `.xcworkspace` を `xcodebuild` でビルドし、iOS シミュレータへのインストールと起動まで行います。

![Swift のビルドが失敗し、クリックできるエラーと Fix with Claude ボタンが出ている](docs/media/build.jpg)

### Claude Code を内蔵
- **Ask** モード：Claude がプロジェクトを読んで質問に答えます。
- **Edit** モード：Claude がファイルを編集し、`swift build` と `swift test` で確かめます。
- **変更の確認**：Claude の編集は行単位の差分で表示され、ファイルごとに残すか戻すかを選べます。
- **⌘K でその場で書き換え**：コードを選んでどうしたいかを書くと、選んだ範囲が置き換わります。
- **Fix with Claude**：ビルドエラーをボタンひとつで Claude に渡します。
- 会話は `--resume` で続きになります。モデルはパネルから Opus、Sonnet、Haiku を選べます。

![Claude の変更を残す前に差分で確認している](docs/media/review.jpg)

### 移動
- ⌘P：ファイル名のあいまい検索で開く。
- ⇧⌘P：コマンドパレットから何でも実行する。
- パレットで `:42` と打つと 42 行目へ移る。

![あいまい検索でファイルを絞り込むコマンドパレット](docs/media/palette.jpg)

## 「Xcode なし」の範囲

| Command Line Tools だけで動くもの | Xcode が入っていれば使うもの（Xcode は起動しない） |
|---|---|
| Swift パッケージのビルド、実行、テスト | `.xcodeproj` / `.xcworkspace` の `xcodebuild` によるビルド |
| Swift スクリプトや単体の `.swift` ファイル | iOS アプリのビルド、シミュレータへのインストールと起動 |
| 補完、診断、定義へのジャンプ | |
| Claude との会話、編集、⌘K の書き換え | |

iOS アプリのビルドには iOS SDK とシミュレータが要ります。Apple はこの 2 つを Xcode.app の中でしか配っていません。Apus は、Xcode が入っていればそれを裏で呼び出します。コードは Apus で書き、Xcode を開く必要はありません。

`xcode-select` が Command Line Tools を指したままでも、Apus は `/Applications` にある Xcode を見つけます。Xcode が必要なコマンドにだけ `DEVELOPER_DIR` を渡すので、システムの設定は変わらず、Swift パッケージは引き続き Command Line Tools でビルドされます。Xcode プロジェクトでは、補完と診断に Xcode の sourcekit-lsp と iOS シミュレータの SDK を使うので、UIKit やアプリ内の別ファイルのコードも解決できます。

## インストール

**必要なもの**
- macOS 14 Sonoma 以降
- Command Line Tools：`xcode-select --install`
- AI 機能を使う場合：[Claude Code](https://claude.com/claude-code)。ターミナルで一度ログインしておいてください

**ダウンロード**

[**Apus.dmg をダウンロード**](https://github.com/karamage/apus/releases/latest/download/Apus.dmg)（Apple シリコン / Intel 対応）し、開いて Apus を「アプリケーション」にドラッグしてください。アプリは Developer ID で署名し、Apple の公証を受けているので、警告なしで開けます。過去のバージョンは [Releases](https://github.com/karamage/apus/releases) にあります。

**ソースからビルド**

自分でビルドすると、ターミナルからフォルダを開く `apus` コマンドも入ります。

```sh
git clone https://github.com/karamage/apus.git
cd apus
scripts/install.sh      # Apus.app を作って /Applications に入れ、apus コマンドを追加する
apus .                  # 今いるフォルダを開く
```

`scripts/bundle.sh` だけを実行すると、インストールせずに `build/Apus.app` を作ります（`scripts/bundle.sh universal` で Apple シリコンと Intel の両方向け）。

## キーボードショートカット

| キー | 操作 |
|---|---|
| ⌘O | フォルダを開く |
| ⇧⌘N | 新しい Swift パッケージ |
| ⌘P / ⇧⌘P | ファイルを開く / コマンドパレット |
| ⌘B / ⌘R / ⌘U | ビルド / 実行 / テスト |
| ⇧⌘K | クリーン |
| ⌘. | 止める |
| ⌘L | Claude に聞く |
| ⇧⌘L | 新しい会話 |
| ⌘K | 選んだ範囲を Claude に書き換えてもらう |
| ⇧⌘D | Claude の変更を確認する |
| ⌘クリック、⌃⌘D | 定義へ移動 |
| ⌃Space | 補完 |
| ⌘/ | コメントの切り替え |
| ⌘] / ⌘[ | インデントを増やす / 減らす |
| ⌘F / ⌥⌘F | 検索 / 検索と置換 |
| ⌘0 / ⌘J | ファイル一覧 / 出力 |
| ⌘+ / ⌘− / ⌥⌘0 | 文字を大きく / 小さく / 元の大きさ |

## Claude の動かし方

Apus は手元の `claude -p` を `--output-format stream-json` 付きで起動し、届いた出力を順に表示します。認証と設定はいつもの Claude Code のものをそのまま使います。API キーを貼る必要はなく、間に Apus のサーバーが入ることもありません。

実行のたびに、同じ制限をかけています。

- `--permission-mode dontAsk` を付けます。利用者の既定の許可モードは引き継がれず、許可していない操作は断られます。
- 他の許可設定がどうであっても、開いたフォルダの外は読むことも書くこともできません。
- **Ask** モードで許すのは読むことだけです。**Edit** モードでは、プロジェクト内のファイル編集と、`swift build`、`swift test`、読み取りだけの `git` コマンドを許します。
- Edit モードで実行する前に、プロジェクト内のテキストファイルの中身を覚えておきます。実行後は変わったところを示し、どのファイルでも元に戻せます。

実際に渡している引数は [`Sources/ApusCore/Claude/ClaudeInvocation.swift`](Sources/ApusCore/Claude/ClaudeInvocation.swift) にあり、テストで確かめています。

## よくある質問

**Xcode なしで Mac で Swift を書けますか？**
書けます。`xcode-select --install` で Command Line Tools を入れてください。Swift コンパイラ、Swift Package Manager、sourcekit-lsp が入っていて、Swift パッケージ、コマンドラインツール、サーバー、スクリプトなら Apus に必要なものはそろいます。

**Xcode なしで iOS アプリをビルドできますか？**
完全にはできません。コードは Apus で書けますが、iOS 向けのコンパイルには iOS SDK とシミュレータが要り、Apple はそれを Xcode.app の中でしか配っていません。Xcode が入っていれば Apus が裏で使うので、Xcode を開く必要はありません。

**Xcode の代わりになりますか？**
Swift パッケージや macOS のコマンドライン開発ならなります。Interface Builder、SwiftUI プレビュー、Instruments、アセットカタログの編集画面はありません。

**Claude の契約は必要ですか？**
AI 機能を使うときだけ必要です。Apus は `claude` コマンドがログインしているアカウントをそのまま使います。エディタ、補完、ビルドは契約がなくても動きます。

**コードがどこかへ送られますか？**
Apus 自身にはサーバーもテレメトリもありません。Claude に質問したときは、手元の Claude Code がいつもどおり Anthropic へリクエストを送ります。

**VS Code と Swift 拡張の組み合わせとは何が違いますか？**
Apus は Swift のためだけに作った AppKit のネイティブアプリです。Electron は使わず、拡張機能の設定も要らず、アプリは 1.8 MB です。Claude の編集は、残す前に差分で確認できます。

## 困ったとき

- **補完や診断が出ない。** `/Applications/Apus.app/Contents/MacOS/Apus --lsp-check <フォルダ> <ファイル.swift>` を実行すると、言語サーバーだけを起動して返ってきた内容を表示します。sourcekit-lsp のバックグラウンドインデックスは、Command Line Tools だけの環境では失敗するので既定で切っています。`APUS_LSP_BGINDEX=1` で有効にできます。
- **プロジェクトを移動したら “missing required module 'SwiftShims'” が出る。** `.build` フォルダが元の場所を覚えているためです。出力パネルの **Clean and rebuild** を押してください。
- **“The claude command was not found.” と出る。** Claude Code を入れ、ターミナルで `claude` が動くか確かめてください。Apus はログインシェルから `PATH` を読むので、ターミナルでしか通っていないコマンドも見つけられます。

## 開発

```sh
swift build && .build/debug/Apus      # ソースから起動する
scripts/test.sh                        # テスト。Xcode がなくても動く
scripts/snapshot.sh out ~/Developer/Tasks Sources/Tasks/TaskStore.swift editor agent
```

コードは `ApusCore`（Foundation だけに依存し、テスト済み。字句解析器、LSP クライアント、`claude` の出力の解析、ビルドの組み立て、差分）と `Apus`（AppKit のアプリ）に分かれています。`scripts/snapshot.sh` はアプリを起動して画面を PNG に書き出し、そのまま終了します。UI の変更の確認にも、この README のスクリーンショットにも使っています。コードの構成と、Apus を小さく保つための決まりは [CLAUDE.md](CLAUDE.md) にまとめてあります。

## コントリビュート

Issue と Pull Request を歓迎します。Apus を Apus たらしめる 2 つの決まりは守ってください。パッケージの依存を足さないことと、目に見えて重くする変更をしないことです。変更を送る前に `scripts/test.sh` を通し、UI の変更には `scripts/snapshot.sh` の画像を添えてください。

## ライセンス

[MIT](LICENSE)。Apus は Apple とも Anthropic とも関係ありません。Swift と Xcode は Apple Inc. の商標です。Claude は Anthropic の商標です。
