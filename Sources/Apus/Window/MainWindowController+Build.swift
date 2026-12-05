import AppKit
import ApusCore

// Build & run
extension MainWindowController {
    func runAction(_ action: BuildAction) {
        guard let workspace else { return }
        if build?.isRunning == true {
            build?.terminate()
            if action == .run, runButton.symbol == "stop.fill" { return }
        }
        workspace.saveAll()
        editor.refreshTabs()
        var planned = BuildPlanner.command(for: action, kind: workspace.kind, activeFile: editor.document?.url, scheme: workspace.scheme)
        // iOS アプリの Run は、シミュレータでビルドして入れて起動するまでを 1 本で行う
        if action == .run, workspace.targetsIOS, let scheme = workspace.scheme {
            switch workspace.kind {
            case .xcodeProject(let url), .xcodeWorkspace(let url):
                planned = BuildCommand(executable: "/bin/sh", arguments: ["-c", XcodeProject.simulatorRunScript(container: url, scheme: scheme)], usesXcode: true)
            default: break
            }
        } else if workspace.targetsIOS, action == .build || action == .test, var command = planned {
            // build は機種を問わない。test は実際に動かすので、具体的なシミュレータを選ぶ
            var destination = "generic/platform=iOS Simulator"
            if action == .test,
                let list = Shell.runSync("/usr/bin/xcrun", ["simctl", "list", "devices", "available", "-j"], timeout: 15, environment: Toolchain.xcodeEnvironment)?.stdout,
                let udid = XcodeProject.preferredSimulator(fromListJSON: list) {
                destination = "id=\(udid)"
            }
            command.arguments.insert(contentsOf: ["-destination", destination], at: max(0, command.arguments.count - 1))
            planned = command
        }
        guard let command = planned else {
            showConsole(true)
            console.begin(action.title)
            console.append(L("Nothing to {0} here. Open a Swift package, or a .swift file to run it as a script.", action.title.lowercased(), action.title), stream: .stderr)
            console.finish(code: 1, duration: 0)
            return
        }
        if command.usesXcode, !Toolchain.hasXcode() {
            showConsole(true)
            console.begin(command.display)
            console.append(L("This is an Xcode project. Building it needs Xcode.app installed (Apus never opens it)."), stream: .stderr)
            console.append(L("Swift packages and scripts build with the Command Line Tools alone."), stream: .stderr)
            console.finish(code: 1, duration: 0)
            return
        }
        showConsole(true)
        console.begin(command.executable == "/bin/sh" ? L("Run on iOS Simulator ({0})", workspace.scheme ?? "") : command.display)
        console.setActions([stopButton()])
        buildStarted = Date()
        workspace.applyBuildIssues([])
        statusBar.activity = action.progressTitle
        setRunning(true)
        let process = StreamingProcess(
            executable: command.executable, arguments: command.arguments, cwd: workspace.root.path,
            environment: command.usesXcode ? Toolchain.xcodeEnvironment : nil,
            onLine: { [weak self] stream, line in
                DispatchQueue.main.async { self?.console.append(line, stream: stream) }
            },
            onExit: { [weak self] code in
                DispatchQueue.main.async { self?.buildFinished(code: code) }
            })
        build = process
        updateHorizon()
        do {
            try process.start()
        } catch {
            console.append(L("Could not start {0}: {1}", command.executable, error.localizedDescription), stream: .stderr)
            buildFinished(code: 127)
        }
    }

    func buildFinished(code: Int32) {
        build = nil
        setRunning(false)
        console.finish(code: code, duration: Date().timeIntervalSince(buildStarted))
        workspace?.applyBuildIssues(console.issues)
        refreshProblems()
        statusBar.activity = ""
        let errors = console.issues.filter { $0.severity == .error }
        var actions: [NSView] = []
        if !errors.isEmpty {
            let fix = FlatButton(L("Fix with Claude"), symbol: "sparkle") { [weak self] in self?.fixErrorsWithClaude() }
            fix.isProminent = true
            actions.append(fix)
        }
        // フォルダを移したり複製したりすると、.build のモジュールキャッシュのパスがずれて必ず失敗する
        let output = console.textView.string
        if code != 0, output.contains("was compiled with module cache path") || output.contains("missing required module 'SwiftShims'") {
            let clean = FlatButton(L("Clean and rebuild"), symbol: "arrow.clockwise") { [weak self] in self?.cleanAndRebuild() }
            clean.isProminent = true
            actions.insert(clean, at: 0)
            console.textView.textStorage?.append(NSAttributedString(
                string: L("The build folder was made at a different path. Clean and rebuild fixes this.\n"),
                attributes: [.font: Theme.ui(12), .foregroundColor: Theme.muted]))
        }
        let close = FlatButton("", symbol: "xmark") { [weak self] in self?.showConsole(false) }
        close.toolTip = L("Hide output (⌘J)")
        actions.append(close)
        console.setActions(actions)
        horizon.set(code == 0 ? .success : (code == 15 || code == -15 ? .idle : .failure))
        updateHorizon()
    }

    func cleanAndRebuild() {
        guard let workspace else { return }
        // swift package clean はキャッシュの食い違いを残すことがあるので、.build を消す
        try? FileManager.default.removeItem(at: workspace.root.appendingPathComponent(".build"))
        runAction(.build)
    }

    func stopButton() -> FlatButton {
        let stop = FlatButton(L("Stop"), symbol: "stop.fill") { [weak self] in self?.build?.terminate() }
        stop.keyHint = "⌘."
        return stop
    }

    func setRunning(_ running: Bool) {
        runButton.symbol = running ? "stop.fill" : "play.fill"
        runButton.title = running ? L("Stop") : L("Run")
        runButton.isProminent = running
    }

    func updateHorizon() {
        if agentBusy || inlineRun != nil {
            horizon.set(.working(Theme.dawn))
        } else if build != nil {
            horizon.set(.working(Theme.sky))
        } else if case .working = horizon.mode {
            horizon.set(.idle)
        }
    }

    func fixErrorsWithClaude() {
        let errors = console.issues.filter { $0.severity == .error }.prefix(20)
        guard let workspace, !errors.isEmpty else { return }
        let list = errors.map { "- \(workspace.relativePath(URL(fileURLWithPath: $0.path))):\($0.line):\($0.column): \($0.message)" }.joined(separator: "\n")
        showAgent(true)
        agentPanel.prefill(L("The build failed with these errors. Fix them, then run the build again to confirm.\n\n{0}", list), send: true)
    }
}

extension BuildAction {
    /// ステータスバーに出す進行中の表示
    var progressTitle: String {
        switch self {
        case .build: return L("Building…")
        case .run: return L("Running…")
        case .test: return L("Testing…")
        case .clean: return L("Cleaning…")
        }
    }
}
