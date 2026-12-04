# CLAUDE.md

Guidance for Claude Code (and humans) working in this repository.

## What this is

Apus is a native macOS IDE for Swift, written in Swift with AppKit. It needs no Xcode: it builds with the Command Line Tools, uses `sourcekit-lsp` for completion and diagnostics, and drives the user's local `claude -p` for AI work. Lightness is a feature: no dependencies, no SwiftUI, no web views, and a CI size budget on the binary.

## Commands

```sh
swift build                    # debug build
scripts/test.sh                # tests (works with Command Line Tools only)
scripts/bundle.sh              # release build -> build/Apus.app (ad-hoc signed)
scripts/install.sh             # copy to /Applications and add the `apus` command
swift scripts/make-icon.swift .  # regenerate Resources/AppIcon.icns from code
scripts/snapshot.sh <out> <folder> <file> welcome editor agent review palette inline complete build
```

`scripts/snapshot.sh` launches the app with `APUS_SNAPSHOT`, renders the window's layer tree to PNG and quits. Use it to check UI changes visually; it is how the screenshots in `docs/media` are made. `Apus --lsp-check <folder> <file>` starts only the language server and prints diagnostics and completions, for debugging toolchain problems.

## Layout

- `Sources/ApusCore/` — Foundation only, fully tested: the Swift lexer (`SwiftLexer`, `TokenDiff`), fuzzy matching, JSON-RPC framing and the LSP client, `claude` stream-json parsing and invocation (`Claude.swift`), project/git scanning, build planning and compiler output parsing, Myers line diff and `ProjectSnapshot`.
- `Sources/Apus/` — the AppKit app. `MainWindow.swift` wires everything; `Editor.swift` is the TextKit 1 editor, gutter, tabs and completion popup; `Agent.swift` is the Claude panel and `AgentSession`; `Overlays.swift` holds the command palette, change review, ⌘K prompt and welcome screen; `Chrome.swift` holds the horizon line, title strip, status bar, sidebar and console.
- `Tests/ApusCoreTests/` — Swift Testing. `Fixtures/stream.jsonl` is a real (sanitized) `claude -p --output-format stream-json` transcript.

## Rules that matter

- **Claude lockdown.** `ClaudeInvocation.arguments` always passes `--permission-mode dontAsk` and settings that block reads and writes outside the working directory (the opened folder). Edit mode allows file edits and `swift build/test`; Ask mode is read-only. Do not widen this without a reason written in the code.
- **Agent changes are reversible.** `AgentSession` snapshots text files before an Edit-mode run and diffs afterwards. Keep that path working; the change review is how users trust the agent.
- **Paths.** Compare file paths with `PathKey.of(...)`. macOS reports `/private/tmp/...` from FSEvents but `standardizedFileURL` gives `/tmp/...`.
- **Weight.** Do not add package dependencies. Prefer layers (`CALayer`, `CAGradientLayer`) over `draw(_:)` for large surfaces; a full-window `draw(_:)` costs ~20 MB of backing store on Retina. Background indexing in sourcekit-lsp stays off by default (`APUS_LSP_BGINDEX=1` enables it).
- **Design.** Colors and fonts come from `Theme`. One accent (dawn gold) marks declarations, focus and Claude's activity; the horizon line at the top of the window is the only place that moves on its own.
- Code comments are written in Japanese; user-facing strings are English.
