import Foundation

/// 開いたフォルダの種類。ビルドの仕方がこれで決まる
public enum ProjectKind: Sendable, Equatable {
    case swiftPackage
    case xcodeProject(URL)
    case xcodeWorkspace(URL)
    case folder

    public var label: String {
        switch self {
        case .swiftPackage: return "Swift Package"
        case .xcodeProject: return "Xcode Project"
        case .xcodeWorkspace: return "Xcode Workspace"
        case .folder: return "Folder"
        }
    }
}

public struct FileNode: Sendable, Hashable {
    public var url: URL
    public var isDirectory: Bool
    public var name: String { url.lastPathComponent }
    public init(url: URL, isDirectory: Bool) {
        self.url = url
        self.isDirectory = isDirectory
    }
}

public enum ProjectScanner {
    /// 一覧にもスナップショットにも入れないディレクトリ
    public static let ignoredNames: Set<String> = [
        ".git", ".build", ".swiftpm", "DerivedData", "build", "Pods", "Carthage", "node_modules", ".DS_Store",
        "xcuserdata", ".idea", ".vscode", "dist", ".index-build",
    ]

    public static func detectKind(_ root: URL) -> ProjectKind {
        let fm = FileManager.default
        if fm.fileExists(atPath: root.appendingPathComponent("Package.swift").path) { return .swiftPackage }
        let entries = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        if let workspace = entries.first(where: { $0.pathExtension == "xcworkspace" }) {
            return .xcodeWorkspace(workspace)
        }
        if let project = entries.first(where: { $0.pathExtension == "xcodeproj" }) { return .xcodeProject(project) }
        return .folder
    }

    /// 1 階層だけ読む。ツリーは開いたときに子を読む
    public static func children(of url: URL) -> [FileNode] {
        let fm = FileManager.default
        guard
            let entries = try? fm.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [])
        else { return [] }
        var nodes: [FileNode] = []
        for entry in entries {
            let name = entry.lastPathComponent
            if ignoredNames.contains(name) { continue }
            if name.hasPrefix("."), name != ".github", name != ".claude" { continue }
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            nodes.append(FileNode(url: entry, isDirectory: isDir))
        }
        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Quick Open 用の全ファイル一覧（ルートからの相対パス）
    public static func allFiles(in root: URL, limit: Int = 20_000) -> [String] {
        var results: [String] = []
        let rootPath = root.standardizedFileURL.path
        guard
            let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [], errorHandler: nil)
        else { return [] }
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            if ignoredNames.contains(name) || (name.hasPrefix(".") && name != ".github") {
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if values?.isPackage == true {
                // .xcodeproj や .xcassets は中身を見せない
                enumerator.skipDescendants()
                continue
            }
            if values?.isDirectory == true { continue }
            let path = url.standardizedFileURL.path
            if path.hasPrefix(rootPath + "/") {
                results.append(String(path.dropFirst(rootPath.count + 1)))
            }
            if results.count >= limit { break }
        }
        return results
    }

    public static func isTextFile(_ url: URL) -> Bool {
        let textExtensions: Set<String> = [
            "swift", "m", "h", "mm", "c", "cpp", "md", "txt", "json", "yml", "yaml", "plist", "toml", "sh",
            "resolved", "strings", "xcconfig", "entitlements", "html", "css", "js", "ts", "py", "rb", "gitignore",
            "metal", "storyboard", "xib", "xml", "pbxproj", "xcstrings", "",
        ]
        return textExtensions.contains(url.pathExtension.lowercased())
    }
}

/// パスを比べられる形にそろえる。macOS の /tmp と /var は /private の下へのシンボリックリンクで、
/// standardizedFileURL は /private を外し、FSEvents は /private を付けたまま通知してくる
public enum PathKey {
    public static func of(_ path: String) -> String {
        var p = (path as NSString).standardizingPath
        for prefix in ["/private/tmp", "/private/var", "/private/etc"] where p == prefix || p.hasPrefix(prefix + "/") {
            p = String(p.dropFirst("/private".count))
        }
        return p
    }

    public static func of(_ url: URL) -> String { of(url.path) }
}

/// Git の状態。プロセスを起こさずに分かるもの（ブランチ名）は .git を直接読む
public enum GitInfo {
    public static func branch(at root: URL) -> String? {
        let head = root.appendingPathComponent(".git/HEAD")
        guard let text = try? String(contentsOf: head, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("ref: refs/heads/") { return String(trimmed.dropFirst("ref: refs/heads/".count)) }
        return String(trimmed.prefix(7))
    }

    public enum Change: Character, Sendable {
        case modified = "M", added = "A", deleted = "D", untracked = "?", renamed = "R"
    }

    /// `git status --porcelain` を解釈する。キーはルートからの相対パス
    public static func parseStatus(_ output: String) -> [String: Change] {
        var result: [String: Change] = [:]
        for line in output.split(separator: "\n") where line.count > 3 {
            let code = line.prefix(2)
            var path = String(line.dropFirst(3))
            if let arrow = path.range(of: " -> ") { path = String(path[arrow.upperBound...]) }
            if path.hasPrefix("\""), path.hasSuffix("\"") { path = String(path.dropFirst().dropLast()) }
            let change: Change
            if code == "??" {
                change = .untracked
            } else if code.contains("A") {
                change = .added
            } else if code.contains("D") {
                change = .deleted
            } else if code.contains("R") {
                change = .renamed
            } else {
                change = .modified
            }
            result[path] = change
        }
        return result
    }
}
