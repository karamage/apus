import AppKit
import ApusCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var controllers: [MainWindowController] = []
    private var pendingPaths: [String] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = buildMenu()
        // Finder から起動すると PATH が足りない。ログインシェルから借りる
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            Environment.resolveLoginPath()
            group.leave()
        }
        _ = group.wait(timeout: .now() + 3)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let env = ProcessInfo.processInfo.environment
        let controller = makeController()
        if env["APUS_SNAPSHOT"] != nil {
            controller.showWindow(nil)
            controller.runSnapshotScenario(env)
            return
        }
        // `apus .` のようにコマンドラインからフォルダを渡されたとき
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let path = args.first ?? pendingPaths.first {
            var isDir: ObjCBool = false
            let url = URL(fileURLWithPath: path).standardizedFileURL
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    controller.openWorkspace(url)
                } else {
                    controller.openWorkspace(url.deletingLastPathComponent())
                    controller.open(url)
                }
            }
        }
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let controller = controllers.first(where: { $0.workspace == nil }) ?? (controllers.isEmpty ? nil : makeController()) {
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                controller.openWorkspace(isDir.boolValue ? url : url.deletingLastPathComponent())
                if !isDir.boolValue { controller.open(url) }
                controller.showWindow(nil)
            } else {
                pendingPaths.append(url.path)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    @discardableResult
    private func makeController() -> MainWindowController {
        let controller = MainWindowController()
        controller.onWorkspaceOpened = { url in AppDelegate.addRecent(url) }
        controllers.append(controller)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: controller.window, queue: .main) { [weak self, weak controller] _ in
            self?.controllers.removeAll { $0 === controller }
        }
        return controller
    }

    @objc func newWindow(_ sender: Any?) {
        let controller = makeController()
        controller.showWindow(nil)
    }

    @objc func openDocument(_ sender: Any?) {
        let controller = controllers.first { $0.workspace == nil } ?? makeController()
        controller.showWindow(nil)
        controller.openFolderPanel()
    }

    @objc func newPackage(_ sender: Any?) {
        let controller = controllers.first { $0.workspace == nil } ?? makeController()
        controller.showWindow(nil)
        controller.newPackage(nil)
    }

    // MARK: Recents

    static func recentFolders() -> [URL] {
        // スクリーンショット用。自分のフォルダ名を写さないための差し替え
        if let demo = ProcessInfo.processInfo.environment["APUS_RECENTS"] {
            return demo.split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        }
        return (UserDefaults.standard.stringArray(forKey: "recentFolders") ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func addRecent(_ url: URL) {
        var list = UserDefaults.standard.stringArray(forKey: "recentFolders") ?? []
        list.removeAll { $0 == url.path }
        list.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(list.prefix(12)), forKey: "recentFolders")
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    // MARK: Menu

    private func buildMenu() -> NSMenu {
        let main = NSMenu()

        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }

        submenu("Apus", [
            item(L("About Apus"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            .separator(),
            languageMenuItem(),
            .separator(),
            item(L("Hide Apus"), #selector(NSApplication.hide(_:)), "h"),
            item(L("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item(L("Show All"), #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item(L("Quit Apus"), #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu(L("File"), [
            item(L("New Swift File…"), #selector(MainWindowController.newFile(_:)), "n"),
            item(L("New Swift Package…"), #selector(newPackage(_:)), "n", [.command, .shift]),
            item(L("New Window"), #selector(newWindow(_:)), "n", [.command, .shift, .option]),
            .separator(),
            item(L("Open Folder…"), #selector(openDocument(_:)), "o"),
            item(L("Go to File…"), #selector(MainWindowController.quickOpen(_:)), "p"),
            item(L("Go to Symbol…"), #selector(MainWindowController.goToSymbol(_:)), "o", [.command, .shift]),
            .separator(),
            item(L("Save"), #selector(MainWindowController.saveDocument(_:)), "s"),
            item(L("Save All"), #selector(MainWindowController.saveAllDocuments(_:)), "s", [.command, .option]),
            .separator(),
            item(L("Close Tab"), #selector(MainWindowController.performClose(_:)), "w"),
            item(L("Close Window"), #selector(NSWindow.performClose(_:)), "w", [.command, .shift]),
            .separator(),
            item(L("Reveal in Finder"), #selector(MainWindowController.revealInFinder(_:)), "r", [.command, .shift, .option]),
            item(L("Open in Terminal"), #selector(MainWindowController.openInTerminal(_:))),
        ])
        submenu(L("Edit"), [
            item(L("Undo"), Selector(("undo:")), "z"),
            item(L("Redo"), Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item(L("Cut"), #selector(NSText.cut(_:)), "x"),
            item(L("Copy"), #selector(NSText.copy(_:)), "c"),
            item(L("Paste"), #selector(NSText.paste(_:)), "v"),
            item(L("Select All"), #selector(NSText.selectAll(_:)), "a"),
            item(L("Select Next Occurrence"), #selector(MainWindowController.selectNextOccurrence(_:)), "d"),
            .separator(),
            findItem(L("Find…"), .showFindInterface, "f", [.command]),
            findItem(L("Find and Replace…"), .showReplaceInterface, "f", [.command, .option]),
            item(L("Find in Project…"), #selector(MainWindowController.findInProject(_:)), "f", [.command, .shift]),
            findItem(L("Find Next"), .nextMatch, "g", [.command]),
            findItem(L("Find Previous"), .previousMatch, "g", [.command, .shift]),
            findItem(L("Use Selection for Find"), .setSearchString, "e", [.command]),
            .separator(),
            item(L("Toggle Comment"), #selector(MainWindowController.toggleComment(_:)), "/"),
            item(L("Indent"), #selector(MainWindowController.indentLines(_:)), "]"),
            item(L("Outdent"), #selector(MainWindowController.outdentLines(_:)), "["),
            item(L("Move Line Up"), #selector(MainWindowController.moveLinesUp(_:))),
            item(L("Move Line Down"), #selector(MainWindowController.moveLinesDown(_:))),
            item(L("Duplicate Line"), #selector(MainWindowController.duplicateLines(_:))),
            item(L("Delete Line"), #selector(MainWindowController.deleteLines(_:))),
            .separator(),
            vimMenuItem(),
        ])
        submenu(L("View"), [
            item(L("Command Palette…"), #selector(MainWindowController.commandPalette(_:)), "p", [.command, .shift]),
            .separator(),
            item(L("Files"), #selector(MainWindowController.toggleSidebar(_:)), "0"),
            item(L("Output"), #selector(MainWindowController.toggleConsole(_:)), "j"),
            item(L("Problems"), #selector(MainWindowController.showProblems(_:)), "m", [.command, .shift]),
            item("Claude", #selector(MainWindowController.toggleAgent(_:)), "l"),
            .separator(),
            item(L("Bigger Text"), #selector(MainWindowController.biggerFont(_:)), "+"),
            item(L("Smaller Text"), #selector(MainWindowController.smallerFont(_:)), "-"),
            item(L("Actual Size"), #selector(MainWindowController.resetFont(_:)), "0", [.command, .option]),
            .separator(),
            item(L("Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        submenu(L("Code"), [
            item(L("Go to Definition"), #selector(MainWindowController.goToDefinition(_:)), "d", [.command, .control]),
            item(L("Find References"), #selector(MainWindowController.findReferences(_:)), "r", [.command, .control]),
            item(L("Quick Help"), #selector(MainWindowController.quickHelp(_:)), "/", [.command, .control]),
            item(L("Rename Symbol…"), #selector(MainWindowController.renameSymbol(_:)), "e", [.command, .control]),
            .separator(),
            item(L("Go Back"), #selector(MainWindowController.navigateBack(_:)), "-", [.control]),
            item(L("Go Forward"), #selector(MainWindowController.navigateForward(_:)), "-", [.control, .shift]),
            .separator(),
            item(L("Next Problem"), #selector(MainWindowController.nextProblem(_:)), "e", [.command, .option]),
            item(L("Previous Problem"), #selector(MainWindowController.previousProblem(_:)), "e", [.command, .option, .shift]),
            .separator(),
            item(L("Rewrite with Claude…"), #selector(MainWindowController.inlineAI(_:)), "k"),
        ])
        submenu(L("Product"), [
            item(L("Build"), #selector(MainWindowController.buildProject(_:)), "b"),
            item(L("Run"), #selector(MainWindowController.runProject(_:)), "r"),
            item(L("Test"), #selector(MainWindowController.testProject(_:)), "u"),
            item(L("Clean"), #selector(MainWindowController.cleanProject(_:)), "k", [.command, .shift]),
            .separator(),
            item(L("Stop"), #selector(MainWindowController.stopAll(_:)), "."),
        ])
        submenu(L("Source Control"), [
            item(L("Show Changes"), #selector(MainWindowController.showSourceControl(_:)), "g", [.control, .shift]),
            item(L("Compare with HEAD"), #selector(MainWindowController.compareWithHead(_:))),
            .separator(),
            item(L("Pull"), #selector(MainWindowController.gitPull(_:))),
            item(L("Push"), #selector(MainWindowController.gitPush(_:))),
        ])
        submenu("Claude", [
            item(L("Ask Claude"), #selector(MainWindowController.toggleAgent(_:)), "l"),
            item(L("New Conversation"), #selector(MainWindowController.newConversation(_:)), "l", [.command, .shift]),
            item(L("Rewrite Selection…"), #selector(MainWindowController.inlineAI(_:)), "k"),
            item(L("Review Changes"), #selector(MainWindowController.reviewChanges(_:)), "d", [.command, .shift]),
        ])
        let windowMenu = NSMenu(title: L("Window"))
        windowMenu.addItem(item(L("Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"))
        windowMenu.addItem(item(L("Zoom"), #selector(NSWindow.performZoom(_:))))
        windowMenu.addItem(.separator())
        windowMenu.addItem(item(L("Previous Tab"), #selector(MainWindowController.selectPreviousTab(_:)), "[", [.command, .shift]))
        windowMenu.addItem(item(L("Next Tab"), #selector(MainWindowController.selectNextTab(_:)), "]", [.command, .shift]))
        windowMenu.addItem(.separator())
        for n in 1...9 {
            let tabItem = item(L("Tab {0}", n), #selector(MainWindowController.selectTabByNumber(_:)), "\(n)", [.command])
            tabItem.tag = n - 1
            windowMenu.addItem(tabItem)
        }
        let windowItem = NSMenuItem(title: L("Window"), action: nil, keyEquivalent: "")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        return main
    }

    // MARK: Vim

    private func vimMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Vim Mode"), action: #selector(toggleVimMode(_:)), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func toggleVimMode(_ sender: Any?) { VimSetting.toggle() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleVimMode(_:)) { item.state = VimSetting.enabled ? .on : .off }
        return true
    }

    // MARK: Language

    /// 「言語」サブメニュー。選んだ値は UserDefaults に残し、次の起動から反映する
    private func languageMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: L("Language"))
        let saved = UserDefaults.standard.string(forKey: Language.defaultsKey)
        let choices: [(String, String?)] = [
            (L("System Default"), nil),
            ("English", Language.english.rawValue),
            ("日本語", Language.japanese.rawValue),
        ]
        for (title, value) in choices {
            let item = NSMenuItem(title: title, action: #selector(chooseLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = saved == value ? .on : .off
            menu.addItem(item)
        }
        let item = NSMenuItem(title: L("Language"), action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    @objc private func chooseLanguage(_ sender: NSMenuItem) {
        let value = sender.representedObject as? String
        if let value {
            UserDefaults.standard.set(value, forKey: Language.defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Language.defaultsKey)
        }
        sender.menu?.items.forEach { $0.state = $0 === sender ? .on : .off }
        let next = Language.resolve(override: value, preferred: Locale.preferredLanguages)
        guard next != Language.current else { return }

        let alert = NSAlert()
        alert.messageText = next == .japanese ? "Apus を再起動すると日本語になります" : "Restart Apus to switch to English"
        alert.informativeText = next == .japanese ? "未保存の変更は保存してから再起動してください。" : "Save your changes before restarting."
        alert.addButton(withTitle: next == .japanese ? "今すぐ再起動" : "Restart Now")
        alert.addButton(withTitle: next == .japanese ? "あとで" : "Later")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        relaunch()
    }

    /// .app として起動しているときだけ自分を開き直す。swift run では終了だけする
    private func relaunch() {
        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" {
            let process = Process()
            // 現在のプロセスが終わるのを待ってから開く
            let script = "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.1; done; open -n \"$0\""
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script, bundle.path]
            try? process.run()
        }
        NSApp.terminate(nil)
    }

    private func findItem(_ title: String, _ action: NSTextFinder.Action, _ key: String, _ modifiers: NSEvent.ModifierFlags) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.tag = action.rawValue
        return item
    }
}
