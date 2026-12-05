import Foundation

/// 定義ジャンプやファイル移動の前後を行き来するための履歴（⌃- / ⌃⇧-）
public struct NavLocation: Sendable, Equatable {
    public var url: URL
    public var line: Int
    public var column: Int

    public init(url: URL, line: Int, column: Int = 0) {
        self.url = url.standardizedFileURL
        self.line = line
        self.column = column
    }
}

public struct NavigationHistory: Sendable {
    private var backStack: [NavLocation] = []
    private var forwardStack: [NavLocation] = []
    private let maxEntries: Int

    public init(maxEntries: Int = 100) {
        self.maxEntries = maxEntries
    }

    public var canGoBack: Bool { !backStack.isEmpty }
    public var canGoForward: Bool { !forwardStack.isEmpty }

    /// ジャンプ前の位置を積む。直前と同じファイルの近い行なら重複させない
    public mutating func record(_ location: NavLocation) {
        if let last = backStack.last,
            PathKey.of(last.url) == PathKey.of(location.url),
            abs(last.line - location.line) <= 5
        {
            backStack[backStack.count - 1] = location
        } else {
            backStack.append(location)
            if backStack.count > maxEntries { backStack.removeFirst() }
        }
        forwardStack.removeAll()
    }

    public mutating func back(from current: NavLocation?) -> NavLocation? {
        guard let target = backStack.popLast() else { return nil }
        if let current { forwardStack.append(current) }
        return target
    }

    public mutating func forward(from current: NavLocation?) -> NavLocation? {
        guard let target = forwardStack.popLast() else { return nil }
        if let current { backStack.append(current) }
        return target
    }
}
