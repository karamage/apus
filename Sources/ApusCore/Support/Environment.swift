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
