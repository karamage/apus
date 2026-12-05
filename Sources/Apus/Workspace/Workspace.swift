import AppKit
import ApusCore
import CoreServices

/// 開いているフォルダ全体の状態
@MainActor
final class Workspace {
    let root: URL
    let kind: ProjectKind
    private(set) var documents: [Document] = []
    private(set) var files: [String] = []
    private(set) var gitStatus: [String: GitInfo.Change] = [:]
    private(set) var branch: String?
    private(set) var lsp: LSPClient?
    private(set) var lspState: LSPState = .off
    private var watcher: FileWatcher?
    private var gitRefreshPending = false
    private var changeTimers: [URL: DispatchWorkItem] = [:]

    enum LSPState: Equatable { case off, starting, ready, unavailable }

    var onDocumentsChanged: (() -> Void)?
    var onDiagnosticsChanged: ((Document) -> Void)?
    var onTreeChanged: (() -> Void)?
    var onGitChanged: (() -> Void)?
    var onLSPStateChanged: (() -> Void)?
    var onExternalReload: ((Document) -> Void)?

    var name: String { root.lastPathComponent }
    /// Xcode プロジェクトのとき、xcodebuild -list で見つけたスキーム
    private(set) var scheme: String?
    private(set) var targetsIOS = false

    init(root: URL) {
        self.root = root.standardizedFileURL
        kind = ProjectScanner.detectKind(root)
        branch = GitInfo.branch(at: root)
        refreshFileList()
        refreshGit()
        watcher = FileWatcher(path: root.path) { [weak self] paths in
            Task { @MainActor in self?.filesChanged(paths) }
        }
        loadXcodeInfo()
        startLSP()
    }

    private func loadXcodeInfo() {
        let container: URL
        switch kind {
        case .xcodeProject(let url), .xcodeWorkspace(let url): container = url
        default: return
        }
        targetsIOS = XcodeProject.targetsIOS(container)
        let flag = container.pathExtension == "xcworkspace" ? "-workspace" : "-project"
        let root = root
        DispatchQueue.global(qos: .utility).async {
            guard Toolchain.hasXcode(),
                let output = Shell.runSync("/usr/bin/xcodebuild", ["-list", "-json", flag, container.lastPathComponent], cwd: root.path, timeout: 60, environment: Toolchain.xcodeEnvironment)?.stdout
            else { return }
            let scheme = XcodeProject.firstScheme(fromListJSON: output)
            DispatchQueue.main.async { [weak self] in self?.scheme = scheme }
        }
    }

    func close() {
        lsp?.shutdown()
        lsp = nil
        watcher = nil
    }

    func relativePath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        let rootPath = root.path
        if path.hasPrefix(rootPath + "/") { return String(path.dropFirst(rootPath.count + 1)) }
        return path
    }

    // MARK: Files

    func refreshFileList() {
        let root = root
        DispatchQueue.global(qos: .userInitiated).async {
            let files = ProjectScanner.allFiles(in: root)
            DispatchQueue.main.async { [weak self] in self?.files = files }
        }
    }

    func refreshGit() {
        guard branch != nil, !gitRefreshPending else { return }
        gitRefreshPending = true
        let root = root
        DispatchQueue.global(qos: .utility).async {
            let output = Shell.runSync("git", ["status", "--porcelain", "-uall"], cwd: root.path, timeout: 5)?.stdout ?? ""
            let status = GitInfo.parseStatus(output)
            let branch = GitInfo.branch(at: root)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.gitRefreshPending = false
                self.gitStatus = status
                self.branch = branch
                self.onGitChanged?()
            }
        }
    }

    private func filesChanged(_ rawPaths: [String]) {
        let paths = rawPaths.map(PathKey.of)
        let relevant = paths.filter { path in
            !path.split(separator: "/").contains { ProjectScanner.ignoredNames.contains(String($0)) && $0 != ".git" }
        }
        let gitTouched = paths.contains { $0.contains("/.git/") }
        let treeTouched = relevant.contains { !$0.contains("/.git/") }
        if treeTouched {
            refreshFileList()
            onTreeChanged?()
            let changed = Set(relevant)
            for document in documents where changed.contains(PathKey.of(document.url)) {
                if document.reloadFromDisk() {
                    lsp?.didChange(document.url, text: document.storage.string)
                    onExternalReload?(document)
                }
            }
        }
        if treeTouched || gitTouched { refreshGit() }
    }

    // MARK: Documents

    func open(_ url: URL) -> Document? {
        let url = url.standardizedFileURL
        if let existing = documents.first(where: { $0.url == url }) { return existing }
        guard let data = try? Data(contentsOf: url) else { return nil }
        // バイナリは開かない（NUL を含むものを目安にする）
        if data.prefix(8000).contains(0) { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let document = Document(url: url, text: text)
        documents.append(document)
        if document.isSwift { lsp?.didOpen(url, text: text) }
        onDocumentsChanged?()
        return document
    }

    func close(_ document: Document) {
        documents.removeAll { $0 === document }
        if document.isSwift { lsp?.didClose(document.url) }
        onDocumentsChanged?()
    }

    func document(for url: URL) -> Document? {
        let url = url.standardizedFileURL
        return documents.first { $0.url == url }
    }

    /// 入力のたびに送ると sourcekit-lsp が追いつかないので、少し待ってまとめて送る
    func textDidChange(_ document: Document) {
        document.recomputeLines()
        guard document.isSwift, let lsp else { return }
        changeTimers[document.url]?.cancel()
        let item = DispatchWorkItem { [weak document] in
            guard let document else { return }
            lsp.didChange(document.url, text: document.storage.string)
        }
        changeTimers[document.url] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    func flushChanges(_ document: Document) {
        guard let item = changeTimers.removeValue(forKey: document.url) else { return }
        item.cancel()
        lsp?.didChange(document.url, text: document.storage.string)
    }

    func save(_ document: Document) throws {
        try document.save()
        if document.isSwift { lsp?.didSave(document.url) }
        refreshGit()
    }

    func saveAll() {
        for document in documents where document.isDirty { try? save(document) }
    }

    // MARK: Build issues

    func applyBuildIssues(_ issues: [BuildIssue]) {
        for document in documents {
            let mine = issues.filter { URL(fileURLWithPath: $0.path).standardizedFileURL == document.url }
            if mine != document.buildIssues {
                document.buildIssues = mine
                onDiagnosticsChanged?(document)
            }
        }
    }

    // MARK: LSP

    private func startLSP() {
        lspState = .starting
        let root = root
        var container: URL?
        switch kind {
        case .xcodeProject(let url), .xcodeWorkspace(let url): container = url
        default: container = nil
        }
        let ios = targetsIOS
        Task { @MainActor [weak self] in
            // sourcekit-lsp を探す処理はプロセスを起こすので、メインスレッドの外で
            let client = await Task.detached { () -> LSPClient? in
                guard let container, let developerDir = Toolchain.xcodeDeveloperDir else { return LSPClient(root: root) }
                // ファイル一覧は裏で作っている最中なので、ここで集め直す
                let swiftFiles = ProjectScanner.allFiles(in: root).filter { $0.hasSuffix(".swift") }
                    .map { root.appendingPathComponent($0).path }
                let env = Toolchain.xcodeEnvironment
                let sdk = ios ? Shell.runSync("/usr/bin/xcrun", ["--sdk", "iphonesimulator", "--show-sdk-path"], timeout: 10, environment: env)?
                    .stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
                #if arch(arm64)
                let arch = "arm64"
                #else
                let arch = "x86_64"
                #endif
                let flags = XcodeProject.fallbackSwiftFlags(
                    sources: swiftFiles, iosSDK: sdk.flatMap { $0.isEmpty ? nil : $0 },
                    deploymentTarget: XcodeProject.pbxprojText(container).flatMap(XcodeProject.iosDeploymentTarget), arch: arch)
                debugLog("lsp fallback flags: \(flags.joined(separator: " "))")
                return LSPClient(root: root, developerDir: developerDir, fallbackSwiftFlags: flags)
            }.value
            guard let self else { return }
            guard let client else {
                self.setLSPState(.unavailable)
                return
            }
            client.onDiagnostics = { [weak self] url, diagnostics in
                Task { @MainActor in self?.receive(diagnostics, for: url) }
            }
            client.onExit = { [weak self] in
                Task { @MainActor in self?.setLSPState(.unavailable) }
            }
            let ok = await client.start()
            guard ok else {
                self.setLSPState(.unavailable)
                return
            }
            self.lsp = client
            for document in self.documents where document.isSwift {
                client.didOpen(document.url, text: document.storage.string)
            }
            self.setLSPState(.ready)
        }
    }

    private func setLSPState(_ state: LSPState) {
        lspState = state
        onLSPStateChanged?()
    }

    private func receive(_ diagnostics: [Diagnostic], for url: URL) {
        guard let document = document(for: url) else { return }
        document.diagnostics = diagnostics
        onDiagnosticsChanged?(document)
    }

    var problemCounts: (errors: Int, warnings: Int) {
        var errors = 0
        var warnings = 0
        for document in documents {
            for d in document.diagnostics {
                if d.severity == .error { errors += 1 } else if d.severity == .warning { warnings += 1 }
            }
        }
        return (errors, warnings)
    }
}
