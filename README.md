<p align="center"><img src="docs/media/icon.png" width="128" height="128" alt=""></p>

<h1 align="center">Apus</h1>

<p align="center"><em>Swift, without the weight.</em></p>

<p align="center">A lightweight, native Swift IDE for macOS that works without Xcode, with Claude Code built in.<br>
<a href="https://karamage.github.io/apus/"><strong>Website</strong></a> · <a href="#install">Install</a> · <a href="README.ja.md">日本語</a></p>

![Apus with the Claude panel open](docs/media/agent.jpg)

Apus is named after the common swift, *Apus apus*, a bird that barely ever lands. It opens in a blink, sits at around 50 MB of memory with a project open, and stays out of the way while Claude works next to you.

| | |
|---|---|
| App size | 1.8 MB (853 KB binary) |
| Memory, project open | ~50 MB (sourcekit-lsp adds ~10 MB) |
| Dependencies | none — Swift, AppKit, and the tools already on your Mac |

Measured with the release build on Apple silicon, macOS 26. The CI fails if the binary grows past 2 MB.

## What it does

- **Edits Swift fast.** A TextKit editor with a hand-written Swift highlighter, auto-indent, bracket pairing, comment toggling and find/replace. Your own declarations glow gold, so the shape of a file reads at a glance.
- **Understands your code.** Completion, diagnostics and go to definition come from `sourcekit-lsp`, which ships with the Command Line Tools. Errors appear inline at the end of the line.
- **Builds and runs.** `swift build`, `swift run` and `swift test` for packages, `swift file.swift` for scripts. Compiler errors become clickable links and inline markers.
- **Works with Claude.** Ask Claude about the project, or let it edit files and run the build. Each change shows up as a diff you can keep or revert, file by file. Select code and press ⌘K to rewrite just that part.
- **Gets around quickly.** ⌘P opens any file by fuzzy name, ⇧⌘P runs any command, `:42` jumps to a line.

![Reviewing Claude’s changes](docs/media/review.jpg)

## What “no Xcode” means

| Works with the Command Line Tools only | Uses Xcode when it is installed (never opens it) |
|---|---|
| Swift packages: build, run, test | `.xcodeproj` / `.xcworkspace` builds via `xcodebuild` |
| Swift scripts and loose `.swift` files | iOS apps: build, install and launch in the Simulator |
| Completion, diagnostics, go to definition | |
| Claude: chat, edits, ⌘K rewrites | |

Building iOS apps needs the iOS SDK and the Simulator, and Apple ships those only inside Xcode.app. Apus calls them from the background when they are there; you write code in Apus and never open Xcode.

## Install

You need macOS 14 or later and the Command Line Tools (`xcode-select --install`). For the Claude features, install [Claude Code](https://claude.com/claude-code) 2.1.314 or later and sign in once in a terminal.

```sh
git clone https://github.com/karamage/apus.git
cd apus
scripts/install.sh      # builds Apus.app, copies it to /Applications, adds the `apus` command
apus .                  # open the current folder
```

`scripts/bundle.sh` alone builds `build/Apus.app` without installing it. The app is ad-hoc signed; on first launch, right-click it and choose Open.

## Keys

| | |
|---|---|
| ⌘O | Open folder |
| ⌘P / ⇧⌘P | Go to file / Command palette |
| ⌘B / ⌘R / ⌘U | Build / Run / Test |
| ⌘. | Stop |
| ⌘L | Ask Claude |
| ⌘K | Rewrite the selection with Claude |
| ⇧⌘D | Review Claude’s changes |
| ⌘-click, ⌃⌘D | Go to definition |
| ⌃Space | Completion |
| ⌘/ | Toggle comment |
| ⌘0 / ⌘J | Files / Output |

## How Claude is run

Apus starts your local `claude -p` with `--output-format stream-json` and shows the stream as it arrives. It uses your existing Claude Code login and settings; there is no API key and nothing goes through Apus’s own servers (there are none).

Every run is locked down the same way:

- `--permission-mode dontAsk`, so your default permission mode is not inherited and anything not allowed is refused.
- Reads and writes outside the opened folder are blocked, whatever else is allowed.
- **Ask** mode allows reading only. **Edit** mode adds editing files in the project and running `swift build`, `swift test` and read-only `git` commands.
- Before an Edit run, Apus remembers the text files in the project. Afterwards it shows what changed and can put any file back.

Follow-up questions continue the same conversation with `--resume`.

## Develop

```sh
swift build && .build/debug/Apus      # run from source
scripts/test.sh                        # tests; works without Xcode
scripts/snapshot.sh out ~/Developer/Tasks Sources/Tasks/TaskStore.swift editor agent
```

`scripts/snapshot.sh` launches the app, renders a scene to PNG and quits; it is how UI changes are checked and how the screenshots here are made. See [CLAUDE.md](CLAUDE.md) for the layout of the code and the rules that keep Apus small.

## License

MIT
