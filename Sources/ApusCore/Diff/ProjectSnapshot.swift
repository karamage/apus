import Foundation

/// エージェント実行前のファイル内容を覚えておき、実行後に何が変わったかを出す
public struct ProjectSnapshot: Sendable {
    public private(set) var contents: [String: Data] = [:]
    public let root: URL

    public static let maxFileSize = 1_000_000
    public static let maxTotalSize = 64_000_000

    public static func capture(_ root: URL) -> ProjectSnapshot {
        var snapshot = ProjectSnapshot(root: root)
        var total = 0
        for relative in ProjectScanner.allFiles(in: root) {
            let url = root.appendingPathComponent(relative)
            guard ProjectScanner.isTextFile(url) else { continue }
            guard let data = try? Data(contentsOf: url), data.count <= maxFileSize else { continue }
            total += data.count
            if total > maxTotalSize { break }
            snapshot.contents[relative] = data
        }
        return snapshot
    }

    public init(root: URL) { self.root = root }

    public struct Change: Sendable, Equatable {
        public enum Kind: Sendable { case modified, added, deleted }
        public var path: String
        public var kind: Kind
        public var before: String
        public var after: String

        public init(path: String, kind: Kind, before: String, after: String) {
            self.path = path
            self.kind = kind
            self.before = before
            self.after = after
        }
    }

    /// touched は claude のツール呼び出しから分かった絶対パス。スナップショットに無い新規ファイルを拾う
    public func changes(touched: Set<String> = []) -> [Change] {
        var result: [Change] = []
        let rootPath = root.standardizedFileURL.path
        var seen = Set<String>()
        for (relative, before) in contents {
            seen.insert(relative)
            let url = root.appendingPathComponent(relative)
            guard let after = try? Data(contentsOf: url) else {
                result.append(Change(path: relative, kind: .deleted, before: String(decoding: before, as: UTF8.self), after: ""))
                continue
            }
            if after != before {
                result.append(
                    Change(
                        path: relative, kind: .modified, before: String(decoding: before, as: UTF8.self),
                        after: String(decoding: after, as: UTF8.self)))
            }
        }
        for absolute in touched {
            let path = URL(fileURLWithPath: absolute).standardizedFileURL.path
            guard path.hasPrefix(rootPath + "/") else { continue }
            let relative = String(path.dropFirst(rootPath.count + 1))
            if seen.contains(relative) { continue }
            seen.insert(relative)
            if let after = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                result.append(Change(path: relative, kind: .added, before: "", after: String(decoding: after, as: UTF8.self)))
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    /// 1 ファイルを実行前の内容に戻す。新規ファイルは消す
    public func revert(_ change: Change) throws {
        let url = root.appendingPathComponent(change.path)
        switch change.kind {
        case .added:
            try FileManager.default.removeItem(at: url)
        case .modified, .deleted:
            guard let data = contents[change.path] else { return }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
    }
}
