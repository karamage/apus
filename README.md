<p align="center"><img src="docs/media/icon.png" width="128" height="128" alt="Apus app icon: a swift flying over a dawn horizon"></p>

<h1 align="center">Apus — a lightweight Swift IDE for macOS, without Xcode</h1>

<p align="center"><em>Swift, without the weight.</em></p>

<p align="center">
  <a href="https://github.com/karamage/apus/actions/workflows/ci.yml"><img src="https://github.com/karamage/apus/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-f4c77d" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-121a2b?logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/app%20size-1.8%20MB-7bd8b0" alt="App size 1.8 MB">
  <img src="https://img.shields.io/badge/dependencies-0-7bd8b0" alt="Zero dependencies">
  <img src="https://img.shields.io/badge/Xcode-not%20required-8db4ff" alt="Xcode not required">
  <a href="https://claude.com/claude-code"><img src="https://img.shields.io/badge/Claude%20Code-built%20in-d97757" alt="Claude Code built in"></a>
</p>

<p align="center">A native macOS code editor for Swift that works with only the Command Line Tools, no Xcode. Completion from sourcekit-lsp, SwiftPM build, run and test, and Claude Code as an AI coding agent.<br>
<a href="https://github.com/karamage/apus/releases/latest/download/Apus.dmg"><strong>Download</strong></a> · <a href="https://karamage.github.io/apus/"><strong>Website</strong></a> · <a href="#install">Install</a> · <a href="#faq">FAQ</a> · <a href="README.ja.md">日本語</a></p>

![Apus, a Swift editor for macOS, with the Claude panel open next to the code](docs/media/agent.jpg)

Apus is named after the common swift, *Apus apus*, a bird that barely ever lands. It opens in a blink, uses about 50 MB of memory with a project open, and stays out of the way while Claude works next to you.

## Contents

- [Why Apus](#why-apus)
- [Features](#features)
- [What “no Xcode” means](#what-no-xcode-means)
- [Install](#install)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [How Claude is run](#how-claude-is-run)
- [FAQ](#faq)
- [Troubleshooting](#troubleshooting)
- [Develop](#develop)
- [Contributing](#contributing)

## Why Apus

Xcode is a multi-gigabyte download that you update with every macOS release, even if all you write is a Swift package, a command-line tool or a server. Apple’s free Command Line Tools already include the Swift compiler, SwiftPM and `sourcekit-lsp`. Apus is the editor that sits on top of them.

| | |
|---|---|
| App size | **1.8 MB** (853 KB binary) |
| Memory, project open | **~50 MB** (sourcekit-lsp runs separately and adds ~10 MB) |
| Dependencies | **none**: Swift, AppKit, and the tools already on your Mac |
| UI | AppKit and Core Animation. No Electron, no web views, no SwiftUI |

Measured with the release build on Apple silicon, macOS 26. The CI fails if the binary grows past 2 MB.

## Features

### Swift editor
- Hand-written Swift syntax highlighter that repaints only what you changed. Your own declarations are drawn in gold, so the shape of a file reads at a glance.
- Auto-indent, bracket and quote pairing, comment toggling, indent and outdent, find and replace.
- Tabs, a file tree with git status colors, and a status bar with branch, problems, cursor position and live memory use.

### Code intelligence (sourcekit-lsp)
- Code completion with fuzzy filtering, as you type or with ⌃Space.
- Errors and warnings as you type, shown inline at the end of the line and in the gutter.
- Go to definition with ⌘-click or ⌃⌘D.

![Swift code completion from sourcekit-lsp in Apus](docs/media/complete.jpg)

### Build, run and test
- `swift build`, `swift run` and `swift test` for Swift packages; `swift file.swift` for scripts.
- Compiler errors become clickable links and inline markers in the editor.
- `xcodebuild` for `.xcodeproj` and `.xcworkspace`, and build, install and launch in the iOS Simulator, when Xcode is installed.

![A failed Swift build with clickable errors and a Fix with Claude button](docs/media/build.jpg)

### Claude Code, built in
- **Ask** mode: Claude reads your project and answers questions.
- **Edit** mode: Claude edits files and runs `swift build` and `swift test` to check its work.
- **Change review**: every edit shows up as a line diff you can keep or revert, file by file.
- **⌘K inline rewrite**: select code and describe the change; the selection is replaced.
- **Fix with Claude**: one button sends build errors to Claude.
- Conversations continue with `--resume`. Pick Opus, Sonnet or Haiku from the panel.

![Reviewing Claude’s changes as a diff before keeping them](docs/media/review.jpg)

### Navigation
- ⌘P: go to any file by fuzzy name.
- ⇧⌘P: run any command from the palette.
- `:42` in the palette jumps to line 42.

![The command palette with fuzzy file search](docs/media/palette.jpg)

## What “no Xcode” means

| Works with the Command Line Tools only | Uses Xcode when it is installed (never opens it) |
|---|---|
| Swift packages: build, run, test | `.xcodeproj` / `.xcworkspace` builds via `xcodebuild` |
| Swift scripts and loose `.swift` files | iOS apps: build, install and launch in the Simulator |
| Completion, diagnostics, go to definition | |
| Claude: chat, edits, ⌘K rewrites | |

Building iOS apps needs the iOS SDK and the Simulator, and Apple ships those only inside Xcode.app. Apus calls them in the background when they are there; you write code in Apus and never open Xcode.

Apus finds Xcode in `/Applications` even when `xcode-select` still points at the Command Line Tools, and passes `DEVELOPER_DIR` only to the commands that need Xcode. Your system setting is left alone, and Swift packages keep building with the Command Line Tools. In Xcode projects, completion and diagnostics use Xcode’s sourcekit-lsp with the iOS Simulator SDK, so UIKit and code in other files of the app resolve.

## Install

**Requirements**
- macOS 14 Sonoma or later
- Command Line Tools: `xcode-select --install`
- For the AI features: [Claude Code](https://claude.com/claude-code), signed in once in a terminal

**Download**

[**Download Apus.dmg**](https://github.com/karamage/apus/releases/latest/download/Apus.dmg) (Apple silicon and Intel), open it and drag Apus to Applications. The app is signed with Developer ID and notarized by Apple, so it opens without warnings. Older versions are on the [Releases](https://github.com/karamage/apus/releases) page.

**Build from source**

Building it yourself also adds the `apus` command for opening folders from a terminal.

```sh
git clone https://github.com/karamage/apus.git
cd apus
scripts/install.sh      # builds Apus.app, copies it to /Applications, adds the `apus` command
apus .                  # open the current folder
```

`scripts/bundle.sh` alone builds `build/Apus.app` without installing it (`scripts/bundle.sh universal` builds for Apple silicon and Intel).

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘O | Open folder |
| ⇧⌘N | New Swift package |
| ⌘P / ⇧⌘P | Go to file / Command palette |
| ⌘B / ⌘R / ⌘U | Build / Run / Test |
| ⇧⌘K | Clean |
| ⌘. | Stop |
| ⌘L | Ask Claude |
| ⇧⌘L | New conversation |
| ⌘K | Rewrite the selection with Claude |
| ⇧⌘D | Review Claude’s changes |
| ⌘-click, ⌃⌘D | Go to definition |
| ⌃Space | Completion |
| ⌘/ | Toggle comment |
| ⌘] / ⌘[ | Indent / Outdent |
| ⌘F / ⌥⌘F | Find / Find and replace |
| ⌘0 / ⌘J | Files / Output |
| ⌘+ / ⌘− / ⌥⌘0 | Bigger / Smaller / Actual size text |

## How Claude is run

Apus starts your local `claude -p` with `--output-format stream-json` and shows the stream as it arrives. It uses your existing Claude Code login and settings; there is no API key to paste and no Apus server in between.

Every run is locked down the same way:

- `--permission-mode dontAsk`, so your default permission mode is not inherited and anything not allowed is refused.
- Reads and writes outside the opened folder are blocked, whatever else is allowed.
- **Ask** mode allows reading only. **Edit** mode adds editing files in the project and running `swift build`, `swift test` and read-only `git` commands.
- Before an Edit run, Apus remembers the text files in the project. Afterwards it shows what changed and can put any file back.

The exact arguments live in [`Sources/ApusCore/Claude/ClaudeInvocation.swift`](Sources/ApusCore/Claude/ClaudeInvocation.swift) and are covered by tests.

## FAQ

**Can I write Swift on a Mac without Xcode?**
Yes. Install the Command Line Tools with `xcode-select --install`. They include the Swift compiler, Swift Package Manager and sourcekit-lsp, which is everything Apus needs for Swift packages, command-line tools, servers and scripts.

**Can I build iOS apps without Xcode?**
Not entirely. You can write the code in Apus, but compiling for iOS needs the iOS SDK and the Simulator, which Apple ships only inside Xcode.app. If Xcode is installed, Apus uses it in the background so you never have to open it.

**Is Apus an Xcode replacement?**
For Swift packages and command-line work on macOS, yes. It has no Interface Builder, SwiftUI previews, Instruments or asset catalog editor.

**Do I need a Claude subscription?**
Only for the AI features. Apus uses whatever account your `claude` command is signed in with. The editor, completion and builds work without it.

**Does Apus send my code anywhere?**
Apus itself has no server and no telemetry. When you ask Claude something, your local Claude Code sends the request to Anthropic as it normally does.

**How is this different from VS Code with the Swift extension?**
Apus is a native AppKit app made only for Swift: no Electron, no extensions to set up, a 1.8 MB app, and Claude’s edits arrive as a diff you review before keeping.

## Troubleshooting

- **No completion or diagnostics.** Run `/Applications/Apus.app/Contents/MacOS/Apus --lsp-check <folder> <file.swift>` to start only the language server and print what it returns. Background indexing in sourcekit-lsp is off by default because it fails with the Command Line Tools alone; set `APUS_LSP_BGINDEX=1` to turn it on.
- **“missing required module 'SwiftShims'” after moving a project.** The `.build` folder remembers its old path. Press **Clean and rebuild** in the output panel.
- **“The claude command was not found.”** Install Claude Code and check that `claude` works in a terminal. Apus reads `PATH` from your login shell, so it finds commands that only your terminal knows about.

## Develop

```sh
swift build && .build/debug/Apus      # run from source
scripts/test.sh                        # tests; works without Xcode
scripts/snapshot.sh out ~/Developer/Tasks Sources/Tasks/TaskStore.swift editor agent
```

The code is split into `ApusCore` (Foundation only and tested: lexer, LSP client, `claude` stream parser, build planning, diff) and `Apus` (the AppKit app). `scripts/snapshot.sh` launches the app, renders a scene to PNG and quits; it is how UI changes are checked and how these screenshots are made. See [CLAUDE.md](CLAUDE.md) for the layout of the code and the rules that keep Apus small.

## Contributing

Issues and pull requests are welcome. Please keep the two rules that define Apus: no package dependencies, and nothing that makes it noticeably heavier. Run `scripts/test.sh` before sending a change, and attach a `scripts/snapshot.sh` image for UI changes.

## License

[MIT](LICENSE). Apus is not affiliated with Apple or Anthropic. Swift and Xcode are trademarks of Apple Inc. Claude is a trademark of Anthropic.
