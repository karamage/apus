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
    public var display: String { ([executable] + arguments).joined(separator: " ") }
    public init(executable: String, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }
}

public enum Toolchain {
    /// xcodebuild は Xcode.app が入っていないと動かない（CommandLineTools の xcodebuild はスタブ）
    public static func hasXcode() -> Bool {
        guard let result = Shell.runSync("/usr/bin/xcodebuild", ["-version"], timeout: 5) else { return false }
        return result.exitCode == 0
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
            return BuildCommand(executable: "xcodebuild", arguments: args)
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
        var project = container
        if container.pathExtension == "xcworkspace" {
            let parent = container.deletingLastPathComponent()
            let entries = (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
            guard let found = entries.first(where: { $0.pathExtension == "xcodeproj" }) else { return false }
            project = found
        }
        guard let text = try? String(contentsOf: project.appendingPathComponent("project.pbxproj"), encoding: .utf8) else {
            return false
        }
        return text.contains("SDKROOT = iphoneos")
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

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
