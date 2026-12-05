import Foundation

/// sourcekit-lsp との 1 本の接続。要求は async で待て、通知はコールバックで受ける
public final class LSPClient: @unchecked Sendable {
    public typealias DiagnosticsHandler = @Sendable (URL, [Diagnostic]) -> Void

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let lock = NSLock()
    private var framer = JSONRPCFramer()
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSON?, Never>] = [:]
    private var versions: [URL: Int] = [:]
    private let rootURL: URL
    private let fallbackSwiftFlags: [String]
    public var onDiagnostics: DiagnosticsHandler?
    public var onExit: (@Sendable () -> Void)?
    public private(set) var isReady = false

    /// developerDir を渡すと、その Xcode に入っている sourcekit-lsp を使う（Xcode プロジェクトは Xcode の SDK と揃える）
    public init?(root: URL, developerDir: String? = nil, fallbackSwiftFlags: [String] = []) {
        let xcodeLSP = developerDir.map { "\($0)/Toolchains/XcodeDefault.xctoolchain/usr/bin/sourcekit-lsp" }
            .flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }
        guard let executable = xcodeLSP ?? Environment.which("sourcekit-lsp") ?? Self.xcrunFind() else { return nil }
        rootURL = root
        self.fallbackSwiftFlags = fallbackSwiftFlags
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = root
        var environment = Environment.childEnvironment
        if xcodeLSP != nil, let developerDir { environment["DEVELOPER_DIR"] = developerDir }
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
    }

    private static func xcrunFind() -> String? {
        guard let result = Shell.runSync("/usr/bin/xcrun", ["--find", "sourcekit-lsp"], timeout: 5),
            result.exitCode == 0
        else { return nil }
        let path = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : path
    }

    public func start() async -> Bool {
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.receive(data)
        }
        process.terminationHandler = { [weak self] _ in
            self?.failAllPending()
            self?.onExit?()
        }
        do { try process.run() } catch { return false }

        let capabilities: JSON = [
            "textDocument": [
                "completion": [
                    "completionItem": ["snippetSupport": true, "labelDetailsSupport": true],
                    "contextSupport": true,
                ],
                "hover": ["contentFormat": ["markdown", "plaintext"]],
                "publishDiagnostics": ["relatedInformation": false],
                "definition": ["linkSupport": false],
                "references": [:],
                "rename": ["prepareSupport": false],
                "synchronization": ["didSave": true],
            ],
            "window": ["workDoneProgress": false],
        ]
        let result = await request(
            "initialize",
            [
                "processId": .number(Double(ProcessInfo.processInfo.processIdentifier)),
                "rootUri": .string(rootURL.absoluteString),
                "capabilities": capabilities,
                // background indexing は既定で切る。CommandLineTools だけの環境では有効にすると
                // 標準ライブラリの読み込みに失敗し、CPU とメモリも大きく使う。APUS_LSP_BGINDEX=1 で有効になる
                "initializationOptions": initializationOptions,
                "workspaceFolders": [["uri": .string(rootURL.absoluteString), "name": .string(rootURL.lastPathComponent)]],
            ], timeout: 30)
        guard result != nil else { return false }
        notify("initialized", [:])
        isReady = true
        return true
    }

    private var initializationOptions: JSON {
        var options: [String: JSON] = ["backgroundIndexing": .bool(ProcessInfo.processInfo.environment["APUS_LSP_BGINDEX"] == "1")]
        if !fallbackSwiftFlags.isEmpty {
            options["fallbackBuildSystem"] = .object(["swiftCompilerFlags": .array(fallbackSwiftFlags.map(JSON.string))])
        }
        return .object(options)
    }

    public func shutdown() {
        guard process.isRunning else { return }
        notify("exit", nil)
        process.terminate()
    }

    // MARK: Documents

    public func didOpen(_ url: URL, text: String, language: String = "swift") {
        lock.lock()
        versions[url] = 1
        lock.unlock()
        notify(
            "textDocument/didOpen",
            ["textDocument": ["uri": .string(url.absoluteString), "languageId": .string(language), "version": 1, "text": .string(text)]])
    }

    public func didChange(_ url: URL, text: String) {
        lock.lock()
        let version = (versions[url] ?? 1) + 1
        versions[url] = version
        lock.unlock()
        notify(
            "textDocument/didChange",
            [
                "textDocument": ["uri": .string(url.absoluteString), "version": .number(Double(version))],
                "contentChanges": [["text": .string(text)]],
            ])
    }

    public func didSave(_ url: URL) {
        notify("textDocument/didSave", ["textDocument": ["uri": .string(url.absoluteString)]])
    }

    public func didClose(_ url: URL) {
        lock.lock()
        versions[url] = nil
        lock.unlock()
        notify("textDocument/didClose", ["textDocument": ["uri": .string(url.absoluteString)]])
    }

    public func completion(_ url: URL, at position: LSPPosition) async -> [CompletionItem] {
        let result = await request(
            "textDocument/completion",
            ["textDocument": ["uri": .string(url.absoluteString)], "position": position.json], timeout: 8)
        let items = result?["items"]?.array ?? result?.array ?? []
        return items.compactMap(CompletionItem.init)
    }

    public func definition(_ url: URL, at position: LSPPosition) async -> Location? {
        let result = await request(
            "textDocument/definition",
            ["textDocument": ["uri": .string(url.absoluteString)], "position": position.json], timeout: 8)
        let first = result?.array?.first ?? result
        guard let uriString = first?["uri"]?.string ?? first?["targetUri"]?.string,
            let uri = URL(string: uriString),
            let range = LSPRange(first?["range"]) ?? LSPRange(first?["targetSelectionRange"])
        else { return nil }
        return Location(uri: uri, range: range)
    }

    public func hover(_ url: URL, at position: LSPPosition) async -> String? {
        let result = await request(
            "textDocument/hover",
            ["textDocument": ["uri": .string(url.absoluteString)], "position": position.json], timeout: 6)
        guard let contents = result?["contents"] else { return nil }
        if let value = contents["value"]?.string { return value }
        if let value = contents.string { return value }
        if let items = contents.array {
            let parts = items.compactMap { item -> String? in
                if let s = item.string { return s }
                if let v = item["value"]?.string {
                    if let lang = item["language"]?.string, !lang.isEmpty {
                        return "```\(lang)\n\(v)\n```"
                    }
                    return v
                }
                return nil
            }
            return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
        }
        return nil
    }

    public func references(_ url: URL, at position: LSPPosition, includeDeclaration: Bool = true) async -> [Location] {
        let result = await request(
            "textDocument/references",
            [
                "textDocument": ["uri": .string(url.absoluteString)],
                "position": position.json,
                "context": ["includeDeclaration": .bool(includeDeclaration)],
            ], timeout: 10)
        guard let items = result?.array else { return [] }
        return items.compactMap { item in
            guard let uriString = item["uri"]?.string,
                let uri = URL(string: uriString),
                let range = LSPRange(item["range"])
            else { return nil }
            return Location(uri: uri, range: range)
        }
    }

    public func rename(_ url: URL, at position: LSPPosition, newName: String) async -> WorkspaceEdit? {
        let result = await request(
            "textDocument/rename",
            [
                "textDocument": ["uri": .string(url.absoluteString)],
                "position": position.json,
                "newName": .string(newName),
            ], timeout: 10)
        guard let result, case .object = result else { return nil }
        var editsByURL: [URL: [TextEdit]] = [:]
        if let changes = result["changes"]?.object {
            for (uriString, value) in changes {
                guard let uri = URL(string: uriString), let array = value.array else { continue }
                let edits = array.compactMap { item -> TextEdit? in
                    guard let range = LSPRange(item["range"]), let newText = item["newText"]?.string else { return nil }
                    return TextEdit(range: range, newText: newText)
                }
                if !edits.isEmpty { editsByURL[uri] = edits }
            }
        }
        if let docChanges = result["documentChanges"]?.array {
            for entry in docChanges {
                guard let uriString = entry["textDocument"]?["uri"]?.string,
                    let uri = URL(string: uriString),
                    let array = entry["edits"]?.array
                else { continue }
                let edits = array.compactMap { item -> TextEdit? in
                    guard let range = LSPRange(item["range"]), let newText = item["newText"]?.string else { return nil }
                    return TextEdit(range: range, newText: newText)
                }
                if !edits.isEmpty { editsByURL[uri, default: []].append(contentsOf: edits) }
            }
        }
        return editsByURL.isEmpty ? nil : WorkspaceEdit(changes: editsByURL)
    }

    // MARK: Transport

    public func request(_ method: String, _ params: JSON, timeout: TimeInterval = 10) async -> JSON? {
        let id = lock.withLock {
            defer { nextID += 1 }
            return nextID
        }
        return await withCheckedContinuation { continuation in
            lock.withLock { pending[id] = continuation }
            send(["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method), "params": params])
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.resolve(id, with: nil)
            }
        }
    }

    public func notify(_ method: String, _ params: JSON?) {
        var message: [String: JSON] = ["jsonrpc": "2.0", "method": .string(method)]
        if let params { message["params"] = params }
        send(.object(message))
    }

    private func send(_ message: JSON) {
        guard process.isRunning else { return }
        let data = JSONRPCFramer.encode(message)
        // 書き込み中にプロセスが落ちると SIGPIPE で道連れになるので、例外を返す API を使う
        try? input.fileHandleForWriting.write(contentsOf: data)
    }

    private func receive(_ data: Data) {
        lock.lock()
        let messages = framer.append(data)
        lock.unlock()
        for message in messages { handle(message) }
    }

    private func handle(_ message: JSON) {
        if let id = message["id"]?.int, message["method"] == nil {
            resolve(id, with: message["result"] ?? .null)
            return
        }
        guard let method = message["method"]?.string else { return }
        if let id = message["id"] {
            // サーバからの要求（workDoneProgress/create など）には空で応える
            send(["jsonrpc": "2.0", "id": id, "result": .null])
            return
        }
        if method == "textDocument/publishDiagnostics",
            let uriString = message["params"]?["uri"]?.string, let uri = URL(string: uriString)
        {
            let diagnostics = (message["params"]?["diagnostics"]?.array ?? []).compactMap { item -> Diagnostic? in
                guard let range = LSPRange(item["range"]), let text = item["message"]?.string else { return nil }
                return Diagnostic(
                    range: range,
                    severity: DiagnosticSeverity(rawValue: item["severity"]?.int ?? 1) ?? .error,
                    message: text, source: item["source"]?.string ?? "sourcekit")
            }
            onDiagnostics?(uri, diagnostics)
        }
    }

    private func resolve(_ id: Int, with value: JSON?) {
        lock.lock()
        let continuation = pending.removeValue(forKey: id)
        lock.unlock()
        continuation?.resume(returning: value)
    }

    private func failAllPending() {
        lock.lock()
        let all = pending
        pending = [:]
        lock.unlock()
        for continuation in all.values { continuation.resume(returning: nil) }
    }
}
