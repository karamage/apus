import Foundation

/// Finder から起動したアプリの PATH は /usr/bin:/bin:/usr/sbin:/sbin しかなく、claude も
/// Homebrew の道具も見つからない。ログインシェルから PATH を借りて、子プロセスすべてに渡す
public enum Environment {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cachedPath: String?

    public static var path: String {
        lock.lock()
        defer { lock.unlock() }
        return cachedPath ?? ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
    }

    /// 起動直後に一度だけ呼ぶ。数百 ms かかるのでメインスレッドでは呼ばない
    public static func resolveLoginPath() {
        let env = ProcessInfo.processInfo.environment
        let shell = env["SHELL"] ?? "/bin/zsh"
        let marker = "__APUS_PATH__"
        let output = Shell.runSync(
            shell, ["-ilc", "printf '\(marker)%s\(marker)' \"$PATH\""], timeout: 5
        )?.stdout ?? ""
        var fromShell = ""
        if let start = output.range(of: marker),
            let end = output.range(of: marker, range: start.upperBound..<output.endIndex)
        {
            fromShell = String(output[start.upperBound..<end.lowerBound])
        }
        let home = NSHomeDirectory()
        let fallback = [
            "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.claude/local",
            "\(home)/.bun/bin", "\(home)/.npm-global/bin",
        ].joined(separator: ":")
        let merged = mergePath(fromShell, env["PATH"] ?? "", fallback)
        lock.lock()
        cachedPath = merged
        lock.unlock()
    }

    /// 前にあるものを優先し、重複を除く
    public static func mergePath(_ paths: String...) -> String {
        var seen = Set<String>()
        var result: [String] = []
        for entry in paths.flatMap({ $0.split(separator: ":").map(String.init) }) where !entry.isEmpty {
            if seen.insert(entry).inserted { result.append(entry) }
        }
        return result.joined(separator: ":")
    }

    public static var childEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = path
        // ビルドログを色付きの制御文字で汚さない
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        return env
    }

    /// PATH から実行ファイルを探す
    public static func which(_ name: String) -> String? {
        if name.contains("/") { return FileManager.default.isExecutableFile(atPath: name) ? name : nil }
        for dir in path.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }
}

public struct ShellResult: Sendable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool
}

public enum Shell {
    /// 短いコマンドを同期で走らせる。git の情報取得や `--version` の確認に使う
    public static func runSync(
        _ executable: String, _ arguments: [String], cwd: String? = nil, timeout: TimeInterval = 10,
        environment: [String: String]? = nil
    ) -> ShellResult? {
        guard let path = Environment.which(executable) ?? (executable.hasPrefix("/") ? executable : nil) else {
            return nil
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment ?? Environment.childEnvironment
        if let cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let collector = OutputCollector()
        out.fileHandleForReading.readabilityHandler = { handle in collector.appendOut(handle.availableData) }
        err.fileHandleForReading.readabilityHandler = { handle in collector.appendErr(handle.availableData) }

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        var timedOut = false
        if done.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            _ = done.wait(timeout: .now() + 1)
        }
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        collector.appendOut(out.fileHandleForReading.readDataToEndOfFile())
        collector.appendErr(err.fileHandleForReading.readDataToEndOfFile())
        return ShellResult(
            exitCode: process.terminationStatus, stdout: collector.stdout, stderr: collector.stderr,
            timedOut: timedOut)
    }

    public static func run(
        _ executable: String, _ arguments: [String], cwd: String? = nil, timeout: TimeInterval = 10
    ) async -> ShellResult? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runSync(executable, arguments, cwd: cwd, timeout: timeout))
            }
        }
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()
    func appendOut(_ data: Data) { lock.lock(); out.append(data); lock.unlock() }
    func appendErr(_ data: Data) { lock.lock(); err.append(data); lock.unlock() }
    var stdout: String { lock.lock(); defer { lock.unlock() }; return String(decoding: out, as: UTF8.self) }
    var stderr: String { lock.lock(); defer { lock.unlock() }; return String(decoding: err, as: UTF8.self) }
}

/// 行単位で出力を流す長時間のプロセス。ビルド、claude、sourcekit-lsp 以外の実行に使う
public final class StreamingProcess: @unchecked Sendable {
    public enum Stream: Sendable { case stdout, stderr }

    private let process = Process()
    private let lock = NSLock()
    private var buffers: [Stream: Data] = [.stdout: Data(), .stderr: Data()]
    private let onLine: @Sendable (Stream, String) -> Void
    private let onExit: @Sendable (Int32) -> Void
    private let group = DispatchGroup()

    public init(
        executable: String, arguments: [String], cwd: String?, environment: [String: String]? = nil,
        onLine: @escaping @Sendable (Stream, String) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) {
        self.onLine = onLine
        self.onExit = onExit
        process.executableURL = URL(fileURLWithPath: Environment.which(executable) ?? executable)
        process.arguments = arguments
        process.environment = environment ?? Environment.childEnvironment
        if let cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
    }

    public var isRunning: Bool { process.isRunning }
    public var processIdentifier: Int32 { process.processIdentifier }

    public func start() throws {
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        attach(out, as: .stdout)
        attach(err, as: .stderr)
        group.enter()
        process.terminationHandler = { [weak self] _ in self?.group.leave() }
        try process.run()
        // パイプの読み切りと終了の両方を待ってから onExit を呼ぶ。終了通知だけを見ると最後の行を取りこぼす
        group.notify(queue: .global()) { [weak self] in
            guard let self else { return }
            self.flushRemainder()
            self.onExit(self.process.terminationStatus)
        }
    }

    public func terminate() {
        guard process.isRunning else { return }
        // claude や swift build は子プロセスを抱える。プロセスグループごと止める
        let pid = process.processIdentifier
        kill(-pid, SIGTERM)
        process.terminate()
    }

    private func attach(_ pipe: Pipe, as stream: Stream) {
        group.enter()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                self?.group.leave()
                return
            }
            self?.consume(data, from: stream)
        }
    }

    private func consume(_ data: Data, from stream: Stream) {
        lock.lock()
        var buffer = buffers[stream, default: Data()]
        buffer.append(data)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            lines.append(String(decoding: lineData, as: UTF8.self))
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        buffers[stream] = buffer
        lock.unlock()
        for line in lines { onLine(stream, line) }
    }

    private func flushRemainder() {
        lock.lock()
        let rest = buffers
        buffers = [:]
        lock.unlock()
        for (stream, data) in rest where !data.isEmpty {
            onLine(stream, String(decoding: data, as: UTF8.self))
        }
    }
}
