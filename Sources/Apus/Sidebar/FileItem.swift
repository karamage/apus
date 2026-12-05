import AppKit
import ApusCore

final class FileItem: NSObject {
    let node: FileNode
    weak var parent: FileItem?
    private var loaded: [FileItem]?

    init(node: FileNode, parent: FileItem?) {
        self.node = node
        self.parent = parent
    }

    var children: [FileItem] {
        if let loaded { return loaded }
        let items = ProjectScanner.children(of: node.url).map { FileItem(node: $0, parent: self) }
        loaded = items
        return items
    }

    func invalidate() { loaded = nil }
    var isLoaded: Bool { loaded != nil }
    var loadedChildren: [FileItem] { loaded ?? [] }
}
