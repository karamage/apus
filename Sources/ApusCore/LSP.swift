import Foundation

/// `Content-Length: N\r\n\r\n{...}` の形のメッセージを、届いたバイト列から切り出す
public struct JSONRPCFramer: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [JSON] {
        buffer.append(data)
        var messages: [JSON] = []
        let separator = Data("\r\n\r\n".utf8)
        while let headerEnd = buffer.range(of: separator) {
            let header = String(decoding: buffer[buffer.startIndex..<headerEnd.lowerBound], as: UTF8.self)
            var length: Int? = nil
            for line in header.split(separator: "\r\n") {
                let parts = line.split(separator: ":", maxSplits: 1)
                if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                    length = Int(parts[1].trimmingCharacters(in: .whitespaces))
                }
            }
            guard let length else {
                // 壊れたヘッダは捨てて次を探す
                buffer.removeSubrange(buffer.startIndex..<headerEnd.upperBound)
                continue
            }
            let bodyStart = headerEnd.upperBound
            guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else { break }
            let bodyEnd = buffer.index(bodyStart, offsetBy: length)
            if let message = JSON.parse(Data(buffer[bodyStart..<bodyEnd])) { messages.append(message) }
            buffer.removeSubrange(buffer.startIndex..<bodyEnd)
        }
        // removeSubrange を重ねるとインデックスがずれていくので、詰め直す
        buffer = Data(buffer)
        return messages
    }

    public static func encode(_ message: JSON) -> Data {
        let body = message.serialized()
        var data = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
        data.append(body)
        return data
    }
}

public struct LSPPosition: Sendable, Equatable, Hashable {
    public var line: Int
    /// UTF-16 単位
    public var character: Int
    public init(line: Int, character: Int) {
        self.line = line
        self.character = character
    }
    var json: JSON { ["line": .number(Double(line)), "character": .number(Double(character))] }
    init?(_ json: JSON?) {
        guard let line = json?["line"]?.int, let character = json?["character"]?.int else { return nil }
        self.line = line
        self.character = character
    }
}

public struct LSPRange: Sendable, Equatable, Hashable {
    public var start: LSPPosition
    public var end: LSPPosition
    init?(_ json: JSON?) {
        guard let start = LSPPosition(json?["start"]), let end = LSPPosition(json?["end"]) else { return nil }
        self.start = start
        self.end = end
    }
    public init(start: LSPPosition, end: LSPPosition) {
        self.start = start
        self.end = end
    }
}

public enum DiagnosticSeverity: Int, Sendable, Comparable {
    case error = 1, warning, information, hint
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct Diagnostic: Sendable, Equatable, Hashable {
    public var range: LSPRange
    public var severity: DiagnosticSeverity
    public var message: String
    public var source: String

    public init(range: LSPRange, severity: DiagnosticSeverity, message: String, source: String) {
        self.range = range
        self.severity = severity
        self.message = message
        self.source = source
    }
}

public struct CompletionItem: Sendable, Equatable {
    public enum Kind: Int, Sendable {
        case text = 1, method, function, constructor, field, variable, `class`, interface, module, property,
            unit, value, `enum`, keyword, snippet, color, file, reference, folder, enumMember, constant,
            `struct`, event, `operator`, typeParameter
    }
    public var label: String
    public var detail: String
    public var kind: Kind
    /// プレースホルダを外した、実際に挿入する文字列
    public var insertText: String
    /// 挿入後のカーソル位置（insertText 内の UTF-16 オフセット）。最初のプレースホルダの位置
    public var cursorOffset: Int?
    public var replaceRange: LSPRange?
    public var filterText: String
    public var sortText: String
}

public struct Location: Sendable, Equatable {
    public var uri: URL
    public var range: LSPRange
}

extension CompletionItem {
    init?(_ json: JSON) {
        guard let label = json["label"]?.string else { return nil }
        self.label = label
        detail = json["detail"]?.string ?? ""
        kind = Kind(rawValue: json["kind"]?.int ?? 1) ?? .text
        filterText = json["filterText"]?.string ?? label
        sortText = json["sortText"]?.string ?? label
        var text = json["textEdit"]?["newText"]?.string ?? json["insertText"]?.string ?? label
        replaceRange = LSPRange(json["textEdit"]?["range"]) ?? LSPRange(json["textEdit"]?["replace"])
        cursorOffset = nil
        if json["insertTextFormat"]?.int == 2 {
            let expanded = Snippet.expand(text)
            text = expanded.text
            cursorOffset = expanded.cursor
        }
        insertText = text
    }
}

/// LSP の snippet（`foo(${1:x}, ${2:y})`）をプレーンテキストに直す
public enum Snippet {
    public static func expand(_ snippet: String) -> (text: String, cursor: Int?) {
        var output: [UInt16] = []
        var cursor: Int? = nil
        let chars = Array(snippet.utf16)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == 0x5C, i + 1 < chars.count {  // \$ や \} のエスケープ
                output.append(chars[i + 1])
                i += 2
                continue
            }
            if c == 0x24, i + 1 < chars.count {  // $
                if chars[i + 1] == 0x7B {  // ${n:placeholder}
                    var j = i + 2
                    while j < chars.count, chars[j] >= 0x30, chars[j] <= 0x39 { j += 1 }
                    if j < chars.count, chars[j] == 0x3A {
                        if cursor == nil { cursor = output.count }
                        j += 1
                        var depth = 1
                        while j < chars.count {
                            if chars[j] == 0x7B { depth += 1 }
                            if chars[j] == 0x7D {
                                depth -= 1
                                if depth == 0 { break }
                            }
                            output.append(chars[j])
                            j += 1
                        }
                        i = j + 1
                        continue
                    } else if j < chars.count, chars[j] == 0x7D {
                        if cursor == nil { cursor = output.count }
                        i = j + 1
                        continue
                    }
                } else if chars[i + 1] >= 0x30, chars[i + 1] <= 0x39 {  // $1, $0
                    if cursor == nil { cursor = output.count }
                    var j = i + 1
                    while j < chars.count, chars[j] >= 0x30, chars[j] <= 0x39 { j += 1 }
                    i = j
                    continue
                }
            }
            output.append(c)
            i += 1
        }
        return (String(utf16CodeUnits: output, count: output.count), cursor)
    }
}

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
        if let value = result?["contents"]?["value"]?.string { return value }
        if let value = result?["contents"]?.string { return value }
        return nil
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
