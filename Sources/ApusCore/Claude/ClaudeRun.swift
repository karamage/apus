import Foundation

/// 1 回の claude 実行。イベントはメインスレッドへ渡す前提で、呼び出し元のキューで受ける
public final class ClaudeRun: @unchecked Sendable {
    private var process: StreamingProcess?
    private let parser = ClaudeEventParser()
    private let lock = NSLock()
    private var stderrTail: [String] = []
    private var sawResult = false
    public private(set) var cancelled = false

    public init() {}

    public static var isAvailable: Bool { Environment.which("claude") != nil }

    public func start(
        _ invocation: ClaudeInvocation, cwd: String, environment: [String: String]? = nil,
        onEvent: @escaping @Sendable (ClaudeEvent) -> Void,
        onFailure: @escaping @Sendable (String) -> Void
    ) {
        let process = StreamingProcess(
            executable: "claude", arguments: invocation.arguments, cwd: cwd, environment: environment,
            onLine: { [weak self] stream, line in
                guard let self else { return }
                if stream == .stderr {
                    self.lock.lock()
                    self.stderrTail.append(line)
                    if self.stderrTail.count > 30 { self.stderrTail.removeFirst() }
                    self.lock.unlock()
                    return
                }
                for event in self.parser.parse(line: line) {
                    if case .finished = event {
                        self.lock.lock()
                        self.sawResult = true
                        self.lock.unlock()
                    }
                    onEvent(event)
                }
            },
            onExit: { [weak self] code in
                guard let self else { return }
                self.lock.lock()
                let sawResult = self.sawResult
                let tail = self.stderrTail.joined(separator: "\n")
                let cancelled = self.cancelled
                self.lock.unlock()
                if !sawResult {
                    if cancelled {
                        onFailure("Stopped.")
                    } else {
                        onFailure(tail.isEmpty ? "claude exited with code \(code)." : tail)
                    }
                }
            })
        self.process = process
        do {
            try process.start()
        } catch {
            onFailure("Could not start claude: \(error.localizedDescription)")
        }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
        process?.terminate()
    }
}
