import AppKit
import ApusCore

final class AppDelegate: NSObject, NSApplicationDelegate {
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
            item("About Apus", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            .separator(),
            item("Hide Apus", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit Apus", #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu("File", [
            item("New Window", #selector(newWindow(_:)), "n", [.command, .shift, .option]),
            item("New Swift Package…", #selector(newPackage(_:)), "n", [.command, .shift]),
            item("Open Folder…", #selector(openDocument(_:)), "o"),
            item("Go to File…", #selector(MainWindowController.quickOpen(_:)), "p"),
            .separator(),
            item("Save", #selector(MainWindowController.saveDocument(_:)), "s"),
            item("Save All", #selector(MainWindowController.saveAllDocuments(_:)), "s", [.command, .option]),
            .separator(),
            item("Close Tab", #selector(MainWindowController.performClose(_:)), "w"),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]),
            .separator(),
            item("Reveal in Finder", #selector(MainWindowController.revealInFinder(_:)), "r", [.command, .shift, .option]),
            item("Open in Terminal", #selector(MainWindowController.openInTerminal(_:))),
        ])
        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            findItem("Find…", .showFindInterface, "f", [.command]),
            findItem("Find and Replace…", .showReplaceInterface, "f", [.command, .option]),
            findItem("Find Next", .nextMatch, "g", [.command]),
            findItem("Find Previous", .previousMatch, "g", [.command, .shift]),
            findItem("Use Selection for Find", .setSearchString, "e", [.command]),
            .separator(),
            item("Toggle Comment", #selector(MainWindowController.toggleComment(_:)), "/"),
            item("Indent", #selector(MainWindowController.indentLines(_:)), "]"),
            item("Outdent", #selector(MainWindowController.outdentLines(_:)), "["),
        ])
        submenu("View", [
            item("Command Palette…", #selector(MainWindowController.commandPalette(_:)), "p", [.command, .shift]),
            .separator(),
            item("Files", #selector(MainWindowController.toggleSidebar(_:)), "0"),
            item("Output", #selector(MainWindowController.toggleConsole(_:)), "j"),
            item("Claude", #selector(MainWindowController.toggleAgent(_:)), "l"),
            .separator(),
            item("Bigger Text", #selector(MainWindowController.biggerFont(_:)), "+"),
            item("Smaller Text", #selector(MainWindowController.smallerFont(_:)), "-"),
            item("Actual Size", #selector(MainWindowController.resetFont(_:)), "0", [.command, .option]),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        submenu("Code", [
            item("Go to Definition", #selector(MainWindowController.goToDefinition(_:)), "d", [.command, .control]),
            item("Rewrite with Claude…", #selector(MainWindowController.inlineAI(_:)), "k"),
        ])
        submenu("Product", [
            item("Build", #selector(MainWindowController.buildProject(_:)), "b"),
            item("Run", #selector(MainWindowController.runProject(_:)), "r"),
            item("Test", #selector(MainWindowController.testProject(_:)), "u"),
            item("Clean", #selector(MainWindowController.cleanProject(_:)), "k", [.command, .shift]),
            .separator(),
            item("Stop", #selector(MainWindowController.stopAll(_:)), "."),
        ])
        submenu("Claude", [
            item("Ask Claude", #selector(MainWindowController.toggleAgent(_:)), "l"),
            item("New Conversation", #selector(MainWindowController.newConversation(_:)), "l", [.command, .shift]),
            item("Rewrite Selection…", #selector(MainWindowController.inlineAI(_:)), "k"),
            item("Review Changes", #selector(MainWindowController.reviewChanges(_:)), "d", [.command, .shift]),
        ])
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        windowMenu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        return main
    }

    private func findItem(_ title: String, _ action: NSTextFinder.Action, _ key: String, _ modifiers: NSEvent.ModifierFlags) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.tag = action.rawValue
        return item
    }
}
