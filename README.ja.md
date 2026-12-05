<p align="center"><img src="docs/media/icon.png" width="128" height="128" alt=""></p>

<h1 align="center">Apus</h1>

<p align="center"><em>Swift, without the weight.</em></p>

<p align="center">Xcode なしで使える、Claude Code 入りの軽量な macOS ネイティブ Swift IDE。<br>
<a href="https://karamage.github.io/apus/ja/"><strong>Web サイト</strong></a> · <a href="#インストール">インストール</a> · <a href="README.md">English</a></p>

![Claude パネルを開いた Apus](docs/media/agent.jpg)

名前はヨーロッパアマツバメの学名 *Apus apus* から取りました。ほとんど地上に降りずに飛び続ける鳥です。Apus は一瞬で起動し、プロジェクトを開いた状態でもメモリは 50 MB ほどです。隣で Claude が作業している間も、手元の作業を邪魔しません。

| | |
|---|---|
| アプリの大きさ | 1.8 MB（実行ファイルは 853 KB） |
| メモリ（プロジェクトを開いた状態） | 約 50 MB（sourcekit-lsp が別に約 10 MB） |
| 依存ライブラリ | なし。Swift と AppKit、Mac に最初から入っている道具だけ |

Apple シリコン、macOS 26 でリリースビルドを測った値です。実行ファイルが 2 MB を超えると CI が落ちるようにしてあります。

## できること

- **Swift を速く書ける。** TextKit のエディタに、手書きの Swift 字句解析器による色分け、自動インデント、括弧の補完、コメントの切り替え、検索と置換を載せています。自分で宣言した名前だけが金色になるので、ファイルの骨格がひと目で読めます。
- **コードを理解する。** 補完、診断、定義へのジャンプは、Command Line Tools に入っている `sourcekit-lsp` が担います。エラーは行末にそのまま表示します。
- **ビルドして動かせる。** パッケージは `swift build`、`swift run`、`swift test`、単体のスクリプトは `swift file.swift` で動かします。コンパイラのエラーは、クリックで該当行へ飛べるリンクと、エディタ内の印になります。
- **Claude と一緒に作業できる。** プロジェクトについて質問するだけでなく、ファイルの編集やビルドの実行も任せられます。Claude が変えた箇所はファイルごとに差分で確認でき、残すか元に戻すかを選べます。コードを選んで ⌘K を押すと、その部分だけを書き換えてもらえます。
- **素早く移動できる。** ⌘P はファイル名のあいまい検索、⇧⌘P はコマンドパレットです。`:42` と打てば 42 行目へ移ります。

![Claude の変更を確認する画面](docs/media/review.jpg)

## 「Xcode なし」の範囲

| Command Line Tools だけで動くもの | Xcode が入っていれば使うもの（Xcode は起動しない） |
|---|---|
| Swift パッケージのビルド、実行、テスト | `.xcodeproj` / `.xcworkspace` の `xcodebuild` によるビルド |
| Swift スクリプトや単体の `.swift` ファイル | iOS アプリのビルド、シミュレータへのインストールと起動 |
| 補完、診断、定義へのジャンプ | |
| Claude との会話、編集、⌘K の書き換え | |

iOS アプリのビルドには iOS SDK とシミュレータが要ります。Apple はこの 2 つを Xcode.app の中でしか配っていません。Apus は、Xcode が入っていればそれを裏で呼び出します。コードは Apus で書き、Xcode を開く必要はありません。

## インストール

macOS 14 以降と Command Line Tools（`xcode-select --install`）が必要です。Claude の機能を使うには、[Claude Code](https://claude.com/claude-code) 2.1.314 以降を入れて、ターミナルで一度ログインしておいてください。

```sh
git clone https://github.com/karamage/apus.git
cd apus
scripts/install.sh      # Apus.app を作って /Applications に入れ、apus コマンドを追加する
apus .                  # 今いるフォルダを開く
```

`scripts/bundle.sh` だけを実行すると、インストールせずに `build/Apus.app` を作ります。アプリはアドホック署名なので、初回は右クリックから「開く」を選んでください。

## キー操作

| | |
|---|---|
| ⌘O | フォルダを開く |
| ⌘P / ⇧⌘P | ファイルを開く / コマンドパレット |
| ⌘B / ⌘R / ⌘U | ビルド / 実行 / テスト |
| ⌘. | 止める |
| ⌘L | Claude に聞く |
| ⌘K | 選んだ範囲を Claude に書き換えてもらう |
| ⇧⌘D | Claude の変更を確認する |
| ⌘クリック、⌃⌘D | 定義へ移動 |
| ⌃Space | 補完 |
| ⌘/ | コメントの切り替え |
| ⌘0 / ⌘J | ファイル一覧 / 出力 |

## Claude の動かし方

Apus は手元の `claude -p` を `--output-format stream-json` 付きで起動し、届いた出力を順に表示します。認証と設定はいつもの Claude Code のものをそのまま使います。API キーは要りません。Apus 自身のサーバーもないので、データが Apus を経由することはありません。

実行のたびに、同じ制限をかけています。

- `--permission-mode dontAsk` を付けます。利用者の既定の許可モードは引き継がれず、許可していない操作は断られます。
- 他の許可設定がどうであっても、開いたフォルダの外は読むことも書くこともできません。
- **Ask** モードで許すのは読むことだけです。**Edit** モードでは、プロジェクト内のファイル編集と、`swift build`、`swift test`、読み取りだけの `git` コマンドを許します。
- Edit モードで実行する前に、プロジェクト内のテキストファイルの中身を覚えておきます。実行後は変わったところを示し、どのファイルでも元に戻せます。

続けて質問すると、`--resume` で同じ会話の続きになります。

## 開発

```sh
swift build && .build/debug/Apus      # ソースから起動する
scripts/test.sh                        # テスト。Xcode がなくても動く
scripts/snapshot.sh out ~/Developer/Tasks Sources/Tasks/TaskStore.swift editor agent
```

`scripts/snapshot.sh` はアプリを起動して画面を PNG に書き出し、そのまま終了します。UI の変更の確認にも、この README のスクリーンショットにも使っています。コードの構成と、Apus を小さく保つための決まりは [CLAUDE.md](CLAUDE.md) にまとめてあります。

## ライセンス

MIT
