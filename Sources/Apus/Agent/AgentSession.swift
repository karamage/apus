import AppKit
import ApusCore

/// Claude との会話と、その間に Claude がしたことの記録。
/// 1 回の質問ごとに `claude -p` を起こし、2 回目からは --resume で同じ会話を続ける
@MainActor
final class AgentSession {
    private(set) var sessionID: String?
    private(set) var isRunning = false
    private(set) var turns = 0
    private var run: ClaudeRun?
    private var snapshot: ProjectSnapshot?
    private var touched = Set<String>()
    private(set) var lastChanges: [ProjectSnapshot.Change] = []
    var lastSnapshot: ProjectSnapshot? { snapshot }
    let root: URL

    var onEvent: ((ClaudeEvent) -> Void)?
    var onFailure: ((String) -> Void)?
    var onRunningChanged: ((Bool) -> Void)?
    var onChanges: (([ProjectSnapshot.Change]) -> Void)?

    init(root: URL) { self.root = root }

    func reset() {
        cancel()
        sessionID = nil
        turns = 0
        lastChanges = []
        snapshot = nil
    }

    func send(_ prompt: String, mode: AgentMode, model: String?, context: String?) {
        guard !isRunning else { return }
        isRunning = true
        onRunningChanged?(true)
        touched = []
        let root = root
        let resume = sessionID
        // 実行前の中身を覚える。ファイル数が多くても別スレッドなので画面は止まらない
        DispatchQueue.global(qos: .userInitiated).async {
            let snapshot = mode == .edit ? ProjectSnapshot.capture(root) : nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.snapshot = snapshot
                let system = """
                    You are working inside Apus, a lightweight native IDE for Swift. The project root is the \
                    current working directory. Apus shows the user every file you change as a diff they can \
                    revert, so edit files directly instead of pasting whole files into the reply. Keep replies \
                    short and concrete. \(mode == .ask ? "This turn is read-only: explain, do not edit." : "") \
                    \(Language.current == .japanese ? "The user's interface is in Japanese; reply in Japanese." : "")
                    \(context ?? "")
                    """
                let invocation = ClaudeInvocation(
                    prompt: prompt, mode: mode, model: model, resumeSessionID: resume, appendSystemPrompt: system)
                let run = ClaudeRun()
                self.run = run
                // Xcode プロジェクトでは、Claude が走らせる xcodebuild にも Xcode の場所を教える。
                // xcode-select が CommandLineTools を指したままでも動くように
                let environment: [String: String]?
                switch ProjectScanner.detectKind(root) {
                case .xcodeProject, .xcodeWorkspace: environment = Toolchain.hasXcode() ? Toolchain.xcodeEnvironment : nil
                default: environment = nil
                }
                run.start(
                    invocation, cwd: root.path, environment: environment,
                    onEvent: { event in
                        DispatchQueue.main.async { [weak self] in self?.handle(event) }
                    },
                    onFailure: { message in
                        DispatchQueue.main.async { [weak self] in self?.fail(message) }
                    })
            }
        }
    }

    func cancel() {
        run?.cancel()
    }

    private func handle(_ event: ClaudeEvent) {
        switch event {
        case .started(let id, _):
            sessionID = id
        case .toolUse(_, let name, _, let path):
            if ToolSummary.isMutating(name), let path { touched.insert(path) }
        case .finished(let result):
            if let id = result.sessionID { sessionID = id }
            turns += 1
            finish()
        default:
            break
        }
        onEvent?(event)
    }

    private func fail(_ message: String) {
        onFailure?(message)
        finish()
    }

    private func finish() {
        guard isRunning else { return }
        isRunning = false
        run = nil
        onRunningChanged?(false)
        guard let snapshot else { return }
        let touched = touched
        DispatchQueue.global(qos: .userInitiated).async {
            let changes = snapshot.changes(touched: touched)
            DispatchQueue.main.async { [weak self] in
                self?.lastChanges = changes
                self?.onChanges?(changes)
            }
        }
    }

    func setDemoChanges(_ changes: [ProjectSnapshot.Change]) { lastChanges = changes }

    func revert(_ change: ProjectSnapshot.Change) throws {
        try snapshot?.revert(change)
        lastChanges.removeAll { $0 == change }
        onChanges?(lastChanges)
    }
}
