import Foundation

/// 開いたフォルダの種類。ビルドの仕方がこれで決まる
public enum ProjectKind: Sendable, Equatable {
    case swiftPackage
    case xcodeProject(URL)
    case xcodeWorkspace(URL)
    case folder

    public var label: String {
        switch self {
        case .swiftPackage: return L("Swift Package")
        case .xcodeProject: return L("Xcode Project")
        case .xcodeWorkspace: return L("Xcode Workspace")
        case .folder: return L("Folder")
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
