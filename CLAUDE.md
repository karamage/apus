# CLAUDE.md

Guidance for Claude Code (and humans) working in this repository.

## What this is

Apus is a native macOS IDE for Swift, written in Swift with AppKit. It needs no Xcode: it builds with the Command Line Tools, uses `sourcekit-lsp` for completion and diagnostics, and drives the user's local `claude -p` for AI work. Lightness is a feature: no dependencies, no SwiftUI, no web views, and a CI size budget on the binary.

## Commands

```sh
swift build                    # debug build
scripts/test.sh                # tests (works with Command Line Tools only)
scripts/bundle.sh              # release build -> build/Apus.app (ad-hoc signed)
scripts/dmg.sh                 # universal, Developer ID signed + notarized -> build/Apus-<version>.dmg (needs notarytool profile `apus-notary`). Upload it to the GitHub release also as `Apus.dmg`: the website links to releases/latest/download/Apus.dmg
scripts/install.sh             # copy to /Applications and add the `apus` command
swift scripts/make-icon.swift .  # regenerate Resources/AppIcon.icns from code
scripts/snapshot.sh <out> <folder> <file> welcome editor agent review palette inline complete build git
```

`scripts/snapshot.sh` launches the app with `APUS_SNAPSHOT`, renders the window's layer tree to PNG and quits. Use it to check UI changes visually; it is how the screenshots in `docs/media` are made. `Apus --lsp-check <folder> <file>` starts only the language server and prints diagnostics and completions, for debugging toolchain problems.

## Layout

- `Sources/ApusCore/` — Foundation only, fully tested. One folder per area:
  - `Syntax/` — `SwiftLexer` and `TokenDiff` (syntax coloring)
  - `LSP/` — JSON-RPC framing, LSP value types, snippets, `LSPClient`
  - `Claude/` — stream-json parsing (`ClaudeEvent`), `ToolSummary`, `ClaudeInvocation` (the lockdown arguments), `ClaudeRun`
  - `Build/` — `Toolchain`, `BuildPlanner`, `BuildOutputParser`, `XcodeProject`
  - `Project/` — `ProjectScanner`, `PathKey`, `GitInfo`
  - `Diff/` — Myers `LineDiff` and `ProjectSnapshot`
  - `Search/` — fuzzy matching
  - `Support/` — `JSON`, login-shell `Environment`, `Shell` and `StreamingProcess`
  - `Localization/` — `L10n` (language choice, `L(...)`) and `Japanese.swift` (the translation table)
- `Sources/Apus/` — the AppKit app. One folder per part of the window:
  - `App/` — `main.swift`, `AppDelegate` (menus), `LSPCheck`, `debugLog`
  - `Window/` — `MainWindowController` wires everything. Its stored state and layout live in `MainWindowController.swift`; behaviour is split into `MainWindowController+Welcome/Workspace/Build/Claude/Panels/Menu/Snapshot.swift`
  - `Workspace/` — `Workspace`, `Document`, `Highlighter`, `FileWatcher`
  - `Editor/` — the TextKit 1 editor (`CodeTextView`), `GutterView`, `TabBar`, `EditorView`, `CompletionPopup`
  - `Agent/` — `AgentSession`, `AgentPanel`, composer, changes bar, empty state, `Markdown` rendering
  - `Overlays/` — `OverlayView`, `CommandPalette`, `ChangeReview` + `DiffTextView`, ⌘K `InlinePrompt`, `WelcomeView`
  - `Chrome/` — horizon line, title strip, status bar
  - `Sidebar/` — file tree; `Console/` — build output and problems
  - `Theme/` — `Theme`, shared controls (`SurfaceView`, `RuleView`, `FlatButton`), small AppKit extensions, `MemoryGauge`
- `Tests/ApusCoreTests/` — Swift Testing, one file per `ApusCore` area (`LexerTests`, `LSPTests`, `ClaudeTests`, ...). `Fixtures/stream.jsonl` is a real (sanitized) `claude -p --output-format stream-json` transcript.

## Rules that matter

- **Claude lockdown.** `ClaudeInvocation.arguments` always passes `--permission-mode dontAsk` and settings that block reads and writes outside the working directory (the opened folder). Edit mode allows file edits and `swift build/test`; Ask mode is read-only. Do not widen this without a reason written in the code.
- **Agent changes are reversible.** `AgentSession` snapshots text files before an Edit-mode run and diffs afterwards. Keep that path working; the change review is how users trust the agent.
- **Paths.** Compare file paths with `PathKey.of(...)`. macOS reports `/private/tmp/...` from FSEvents but `standardizedFileURL` gives `/tmp/...`.
- **Weight.** Do not add package dependencies. Prefer layers (`CALayer`, `CAGradientLayer`) over `draw(_:)` for large surfaces; a full-window `draw(_:)` costs ~20 MB of backing store on Retina. Background indexing in sourcekit-lsp stays off by default (`APUS_LSP_BGINDEX=1` enables it).
- **Design.** Colors and fonts come from `Theme`. One accent (dawn gold) marks declarations, focus and Claude's activity; the horizon line at the top of the window is the only place that moves on its own.
- Code comments are written in Japanese. User-facing strings go through `L("English text")`; put values in as `L("Read {0}", name)`, never by interpolation. Add each new key with its translation to `ApusCore/Localization/Japanese.swift`; `LocalizationTests` fails on missing or unused keys. The language follows macOS (Apus menu › Language overrides it; `APUS_LANG=ja` forces it, e.g. for `scripts/snapshot.sh`). Prompts sent to Claude stay in English.
