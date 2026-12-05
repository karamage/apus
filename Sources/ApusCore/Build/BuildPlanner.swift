import Foundation

public enum BuildAction: String, Sendable, CaseIterable {
    case build, run, test, clean

    public var title: String {
        switch self {
        case .build: return L("Build")
        case .run: return L("Run")
        case .test: return L("Test")
        case .clean: return L("Clean")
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
