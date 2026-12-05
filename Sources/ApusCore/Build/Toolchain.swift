import Foundation

public enum Toolchain {
    /// xcodebuild は Xcode.app が入っていないと動かない（CommandLineTools の xcodebuild はスタブ）
    public static func hasXcode() -> Bool { xcodeDeveloperDir != nil }

    /// 使う Xcode の Developer ディレクトリ。一度だけ調べる
    public static let xcodeDeveloperDir: String? = {
        let fm = FileManager.default
        let selected = Shell.runSync("/usr/bin/xcode-select", ["-p"], timeout: 5)?.stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let apps = ((try? fm.contentsOfDirectory(atPath: "/Applications")) ?? [])
            .filter { $0.hasPrefix("Xcode") && $0.hasSuffix(".app") }
            .map { "/Applications/\($0)" }
        return resolveXcodeDeveloperDir(
            environment: ProcessInfo.processInfo.environment["DEVELOPER_DIR"], selected: selected, applications: apps,
            hasXcodebuild: { fm.isExecutableFile(atPath: "\($0)/usr/bin/xcodebuild") })
    }()

    /// xcode-select が CommandLineTools を指したままでも、入っている Xcode.app を見つける。
    /// システムの設定（sudo xcode-select -s）は変えず、Xcode を使うコマンドにだけ DEVELOPER_DIR を渡す
    public static func resolveXcodeDeveloperDir(
        environment: String?, selected: String?, applications: [String], hasXcodebuild: (String) -> Bool
    ) -> String? {
        func isXcode(_ dir: String) -> Bool { !dir.contains("CommandLineTools") && hasXcodebuild(dir) }
        if let environment, isXcode(environment) { return environment }
        if let selected, isXcode(selected) { return selected }
        // Xcode.app を最優先し、次にベータでないもの、最後にベータ
        let ordered = applications.sorted { a, b in
            func rank(_ path: String) -> Int {
                path.hasSuffix("/Xcode.app") ? 0 : (path.lowercased().contains("beta") ? 2 : 1)
            }
            return (rank(a), a) < (rank(b), b)
        }
        return ordered.map { "\($0)/Contents/Developer" }.first(where: isXcode)
    }

    /// Xcode を使うコマンド向けの環境変数
    public static var xcodeEnvironment: [String: String] {
        var env = Environment.childEnvironment
        if let dir = xcodeDeveloperDir { env["DEVELOPER_DIR"] = dir }
        return env
    }

    public static func swiftVersion() -> String? {
        guard let result = Shell.runSync("swift", ["--version"], timeout: 10), result.exitCode == 0 else {
            return nil
        }
        let text = result.stdout + result.stderr
        guard let range = text.range(of: #"Swift version [0-9.]+"#, options: .regularExpression) else { return nil }
        return String(text[range]).replacingOccurrences(of: "Swift version ", with: "")
    }
}
