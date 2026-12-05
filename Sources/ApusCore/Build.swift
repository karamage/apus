import Foundation

public enum BuildAction: String, Sendable, CaseIterable {
    case build, run, test, clean

    public var title: String {
        switch self {
        case .build: return "Build"
        case .run: return "Run"
        case .test: return "Test"
        case .clean: return "Clean"
        }
    }
}

public struct BuildCommand: Sendable, Equatable {
    public var executable: String
    public var arguments: [String]
    /// xcodebuild や simctl を使う。Xcode の DEVELOPER_DIR を渡して走らせる
    public var usesXcode: Bool
    public var display: String { ([executable] + arguments).joined(separator: " ") }
    public init(executable: String, arguments: [String], usesXcode: Bool = false) {
        self.executable = executable
        self.arguments = arguments
        self.usesXcode = usesXcode
    }
}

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

public enum BuildPlanner {
    /// 開いているフォルダとファイルから、実行するコマンドを決める
    public static func command(
        for action: BuildAction, kind: ProjectKind, activeFile: URL?, scheme: String? = nil
    ) -> BuildCommand? {
        switch kind {
        case .swiftPackage:
            switch action {
            case .build: return BuildCommand(executable: "swift", arguments: ["build"])
            case .run: return BuildCommand(executable: "swift", arguments: ["run"])
            case .test: return BuildCommand(executable: "swift", arguments: ["test"])
            case .clean: return BuildCommand(executable: "swift", arguments: ["package", "clean"])
            }
        case .xcodeProject(let url), .xcodeWorkspace(let url):
            let flag = url.pathExtension == "xcworkspace" ? "-workspace" : "-project"
            var args = [flag, url.lastPathComponent]
            if let scheme { args += ["-scheme", scheme] }
            switch action {
            case .build, .run: args += ["build"]
            case .test: args += ["test"]
            case .clean: args += ["clean"]
            }
            return BuildCommand(executable: "xcodebuild", arguments: args, usesXcode: true)
        case .folder:
            guard let file = activeFile, file.pathExtension == "swift" else { return nil }
            switch action {
            case .run: return BuildCommand(executable: "swift", arguments: [file.lastPathComponent])
            case .build:
                return BuildCommand(
                    executable: "swiftc", arguments: ["-typecheck", file.lastPathComponent])
            case .test, .clean: return nil
            }
        }
    }
}

/// コンパイラの出力 `path:line:col: error: message` を拾う
public struct BuildIssue: Sendable, Hashable {
    public var path: String
    public var line: Int
    public var column: Int
    public var severity: DiagnosticSeverity
    public var message: String
}

public enum BuildOutputParser {
    private static let pattern = try! NSRegularExpression(
        pattern: #"^(/[^:]+):(\d+):(?:(\d+):)?\s*(error|warning|note):\s*(.*)$"#)

    public static func parse(line: String) -> BuildIssue? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = pattern.firstMatch(in: line, range: range) else { return nil }
        func group(_ i: Int) -> String? {
            guard let r = Range(match.range(at: i), in: line) else { return nil }
            return String(line[r])
        }
        guard let path = group(1), let lineNumber = group(2).flatMap(Int.init), let level = group(4),
            let message = group(5)
        else { return nil }
        let severity: DiagnosticSeverity
        switch level {
        case "error": severity = .error
        case "warning": severity = .warning
        default: severity = .information
        }
        return BuildIssue(
            path: path, line: lineNumber, column: group(3).flatMap(Int.init) ?? 1, severity: severity,
            message: message)
    }
}

/// Xcode プロジェクトの補助情報。xcodebuild は Xcode.app があるときだけ動く
public enum XcodeProject {
    /// `xcodebuild -list -json` の出力から最初のスキームを選ぶ
    public static func firstScheme(fromListJSON text: String) -> String? {
        guard let json = JSON.parse(text) else { return nil }
        let schemes = json["project"]?["schemes"]?.array ?? json["workspace"]?["schemes"]?.array ?? []
        return schemes.compactMap(\.string).first
    }

    /// pbxproj に iOS の SDK 指定があるか。ビルド設定を全部読むより桁違いに速い
    public static func targetsIOS(_ container: URL) -> Bool {
        pbxprojText(container)?.contains("SDKROOT = iphoneos") ?? false
    }

    /// project.pbxproj の中身。ワークスペースなら隣の .xcodeproj を読む
    public static func pbxprojText(_ container: URL) -> String? {
        var project = container
        if container.pathExtension == "xcworkspace" {
            let parent = container.deletingLastPathComponent()
            let entries = (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
            guard let found = entries.first(where: { $0.pathExtension == "xcodeproj" }) else { return nil }
            project = found
        }
        return try? String(contentsOf: project.appendingPathComponent("project.pbxproj"), encoding: .utf8)
    }

    /// pbxproj の IPHONEOS_DEPLOYMENT_TARGET のうち一番低いもの
    public static func iosDeploymentTarget(pbxproj text: String) -> String? {
        let pattern = #"IPHONEOS_DEPLOYMENT_TARGET = "?([0-9.]+)"?;"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let versions = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
        return versions.min { $0.compare($1, options: .numeric) == .orderedAscending }
    }

    /// Xcode プロジェクトのビルド設定は sourcekit-lsp からは見えない。
    /// ファイル単体で解析すると @main がスクリプト扱いでエラーになり、他のファイルの型も見えないので、
    /// ライブラリとして、アプリのソース一式と、iOS なら iOS シミュレータの SDK で解析させる
    public static func fallbackSwiftFlags(sources: [String], iosSDK: String?, deploymentTarget: String?, arch: String) -> [String] {
        var flags = ["-parse-as-library"]
        if let iosSDK {
            flags += ["-sdk", iosSDK, "-target", "\(arch)-apple-ios\(deploymentTarget ?? "17.0")-simulator"]
        }
        // テストのファイルは XCTest を読み込むので、アプリ本体の解析には混ぜない
        return flags + sources.filter { !$0.contains("Tests/") && !$0.contains("Tests.swift") }
    }

    /// iOS シミュレータでビルドして起動するシェルスクリプト。手順を 1 本の出力として見せるため、まとめて /bin/sh に渡す
    public static func simulatorRunScript(container: URL, scheme: String) -> String {
        let flag = container.pathExtension == "xcworkspace" ? "-workspace" : "-project"
        let dd = ".build/apus-derived"
        return """
            set -e
            UDID=$(xcrun simctl list devices booted | grep -Eo '[0-9A-F-]{36}' | head -1)
            if [ -z "$UDID" ]; then
              UDID=$(xcrun simctl list devices available | grep -E 'iPhone' | grep -Eo '[0-9A-F-]{36}' | head -1)
              echo "Booting simulator $UDID"
              xcrun simctl boot "$UDID" || true
            fi
            open -a Simulator
            xcodebuild \(flag) \(shellQuote(container.lastPathComponent)) -scheme \(shellQuote(scheme)) -destination "id=$UDID" -derivedDataPath \(dd) build
            APP=$(find \(dd)/Build/Products -maxdepth 2 -name '*.app' -path '*iphonesimulator*' | head -1)
            BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")
            echo "Installing $BUNDLE"
            xcrun simctl install "$UDID" "$APP"
            xcrun simctl launch --console-pty "$UDID" "$BUNDLE"
            """
    }

    /// `xcrun simctl list devices available -j` の出力から、起動中のもの、なければ最初の iPhone を選ぶ
    public static func preferredSimulator(fromListJSON text: String) -> String? {
        guard let runtimes = JSON.parse(text)?["devices"]?.object else { return nil }
        // 新しいランタイムを先に見る
        let devices = runtimes.keys.sorted(by: >).flatMap { runtimes[$0]?.array ?? [] }
        func udid(_ device: JSON) -> String? { device["udid"]?.string }
        if let booted = devices.first(where: { $0["state"]?.string == "Booted" }) { return udid(booted) }
        return devices.first(where: { ($0["name"]?.string ?? "").hasPrefix("iPhone") }).flatMap(udid)
    }

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
