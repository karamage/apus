import AppKit
import ApusCore

// Welcome
extension MainWindowController {
    func showWelcome() {
        let view = WelcomeView()
        view.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(view, positioned: .below, relativeTo: horizon)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: root.topAnchor),
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view.onOpenFolder = { [weak self] in self?.openFolderPanel() }
        view.onNewPackage = { [weak self] in self?.newPackage(nil) }
        view.onOpenRecent = { [weak self] url in self?.openWorkspace(url) }
        view.recents = AppDelegate.recentFolders()
        welcome = view
        titleStrip.isHidden = true
        statusBar.isHidden = true
        mainSplit.isHidden = true
        // 道具が揃っているかを確かめる（数百 ms かかるので裏で）
        DispatchQueue.global(qos: .userInitiated).async {
            let swift = Toolchain.swiftVersion()
            let claude = Shell.runSync("claude", ["--version"], timeout: 8)
            let claudeVersion = claude?.stdout.split(separator: " ").first.map(String.init) ?? ""
            let lsp = Environment.which("sourcekit-lsp") != nil
            let xcode = Toolchain.hasXcode()
            DispatchQueue.main.async {
                view.toolchain = [
                    ("Swift", swift != nil, swift ?? L("not found")),
                    ("Claude Code", claude?.exitCode == 0, claude?.exitCode == 0 ? claudeVersion : L("not found")),
                    ("sourcekit-lsp", lsp, ""),
                    ("Xcode", xcode, xcode ? L("found, used for iOS targets") : L("not needed")),
                ]
            }
        }
    }

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Open")
        panel.message = L("Choose a Swift package, an Xcode project folder, or any folder of Swift files.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openWorkspace(url)
    }

    @objc func newPackage(_ sender: Any?) {
        let panel = NSSavePanel()
        panel.title = L("New Swift Package")
        panel.prompt = L("Create")
        panel.nameFieldStringValue = "MyPackage"
        panel.message = L("Apus runs swift package init in a new folder with this name.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        let result = Shell.runSync("swift", ["package", "init", "--type", "executable"], cwd: url.path, timeout: 30)
        if result?.exitCode != 0 {
            let alert = NSAlert()
            alert.messageText = L("swift package init failed")
            alert.informativeText = result?.stderr ?? L("The swift command was not found.")
            alert.runModal()
            return
        }
        openWorkspace(url)
        open(url.appendingPathComponent("Sources/main.swift"))
    }
}
