import AppKit
import ApusCore
import CoreServices

/// 開いている 1 ファイル。テキストは NSTextStorage のまま持ち、タブを切り替えても
/// 色分けもアンドゥ履歴も作り直さない
@MainActor
final class Document {
    let url: URL
    let storage = NSTextStorage()
    let undoManager = UndoManager()
    let highlighter: Highlighter?
    private(set) var savedText: String
    var isDirty: Bool { storage.string != savedText }
    var diagnostics: [Diagnostic] = []
    /// ビルドの出力から拾った問題。LSP の診断と重ねて表示する
    var buildIssues: [BuildIssue] = []
    var selection = NSRange(location: 0, length: 0)
    var scrollOrigin: NSPoint = .zero
    private(set) var lineStarts: [Int] = [0]

    var isSwift: Bool { url.pathExtension == "swift" }
    var name: String { url.lastPathComponent }

    init(url: URL, text: String) {
        self.url = url
        savedText = text
        highlighter = url.pathExtension == "swift" ? Highlighter() : nil
        storage.setAttributedString(NSAttributedString(string: text, attributes: Self.baseAttributes))
        highlighter?.attach(to: storage)
        recomputeLines()
    }

    static var baseAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.18
        return [.font: Theme.code, .foregroundColor: Theme.text, .paragraphStyle: paragraph, .ligature: 0]
    }

    func recomputeLines() {
        let ns = storage.string as NSString
        var starts = [0]
        starts.reserveCapacity(ns.length / 30)
        let length = ns.length
        var index = 0
        let buffer = UnsafeMutablePointer<unichar>.allocate(capacity: 4096)
        defer { buffer.deallocate() }
        while index < length {
            let chunk = min(4096, length - index)
            ns.getCharacters(buffer, range: NSRange(location: index, length: chunk))
            for offset in 0..<chunk where buffer[offset] == 0x0A {
                starts.append(index + offset + 1)
            }
            index += chunk
        }
        lineStarts = starts
    }

    /// 0 始まりの行番号
    func line(at location: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= location { low = mid } else { high = mid - 1 }
        }
        return low
    }

    func position(at location: Int) -> LSPPosition {
        let line = line(at: location)
        return LSPPosition(line: line, character: location - lineStarts[line])
    }

    func location(of position: LSPPosition) -> Int {
        guard position.line < lineStarts.count else { return storage.length }
        let start = lineStarts[position.line]
        let end = position.line + 1 < lineStarts.count ? lineStarts[position.line + 1] - 1 : storage.length
        return min(start + position.character, max(start, end))
    }

    func range(of range: LSPRange) -> NSRange {
        let start = location(of: range.start)
        let end = max(start, location(of: range.end))
        return NSRange(location: start, length: end - start)
    }

    func save() throws {
        let text = storage.string
        try text.write(to: url, atomically: true, encoding: .utf8)
        savedText = text
    }

    /// 外部（主に Claude）がファイルを書き換えたとき。未保存の変更があれば上書きしない
    @discardableResult
    func reloadFromDisk() -> Bool {
        guard !isDirty, let text = try? String(contentsOf: url, encoding: .utf8), text != savedText else {
            return false
        }
        savedText = text
        // 全置換ではなく変わった区間だけ差し替える。カーソル位置とスクロールが飛ばない
        let old = storage.string as NSString
        let new = text as NSString
        var prefix = 0
        let limit = min(old.length, new.length)
        while prefix < limit, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix,
            old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix)
        {
            suffix += 1
        }
        let replaced = NSRange(location: prefix, length: old.length - prefix - suffix)
        let replacement = new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix))
        storage.beginEditing()
        storage.replaceCharacters(in: replaced, with: NSAttributedString(string: replacement, attributes: Self.baseAttributes))
        storage.endEditing()
        undoManager.removeAllActions()
        recomputeLines()
        return true
    }
}

/// 色分け。テキストが変わるたびに全文を字句解析し（速い）、色を塗り直すのは前回と違う区間だけ（遅い操作）
@MainActor
final class Highlighter: NSObject, NSTextStorageDelegate {
    private var tokens: [Token] = []
    private let lexer = SwiftLexer()

    func attach(to storage: NSTextStorage) {
        storage.delegate = self
        tokens = lexer.tokenize(storage.string)
        paint(storage, range: NSRange(location: 0, length: storage.length), tokens: tokens)
    }

    func refreshAll(_ storage: NSTextStorage) {
        storage.beginEditing()
        storage.addAttributes(Document.baseAttributes, range: NSRange(location: 0, length: storage.length))
        paint(storage, range: NSRange(location: 0, length: storage.length), tokens: tokens)
        storage.endEditing()
    }

    nonisolated func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            let newTokens = lexer.tokenize(textStorage.string)
            let dirty = TokenDiff.dirtyRange(old: tokens, new: newTokens, editedRange: editedRange, delta: delta)
            tokens = newTokens
            let clamped = NSIntersectionRange(dirty, NSRange(location: 0, length: textStorage.length))
            paint(textStorage, range: clamped, tokens: newTokens)
        }
    }

    private func paint(_ storage: NSTextStorage, range: NSRange, tokens: [Token]) {
        guard range.length > 0 else { return }
        storage.addAttributes([.foregroundColor: Theme.text, .font: Theme.code], range: range)
        // 範囲の頭にかかるトークンを二分探索で探す
        var low = 0
        var high = tokens.count
        while low < high {
            let mid = (low + high) / 2
            if tokens[mid].end <= range.location { low = mid + 1 } else { high = mid }
        }
        let end = range.location + range.length
        var index = low
        let italic = Theme.codeItalic
        let medium = Theme.codeMedium
        while index < tokens.count, tokens[index].location < end {
            let token = tokens[index]
            index += 1
            if token.kind == .plain { continue }
            let tokenRange = NSIntersectionRange(NSRange(location: token.location, length: token.length), range)
            guard tokenRange.length > 0 else { continue }
            storage.addAttribute(.foregroundColor, value: Theme.color(for: token.kind), range: tokenRange)
            switch token.kind {
            case .comment, .docComment: storage.addAttribute(.font, value: italic, range: tokenRange)
            case .declarationName, .declarationKeyword: storage.addAttribute(.font, value: medium, range: tokenRange)
            default: break
            }
        }
    }
}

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

/// FSEvents でフォルダ以下の変化を受ける。Claude がファイルを書き換えたら、開いているタブにすぐ反映する
final class FileWatcher {
    private var stream: FSEventStreamRef?
    private let handler: ([String]) -> Void

    init(path: String, handler: @escaping ([String]) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
            let array = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            watcher.handler(Array(array.prefix(count)))
        }
        stream = FSEventStreamCreate(
            nil, callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.15,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
