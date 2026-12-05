import AppKit
import ApusCore

/// ファイルツリー。展開されたフォルダだけを読む
final class SidebarView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let outline = NSOutlineView()
    let scroll = NSScrollView()
    private let header = label("", font: Theme.ui(11, .semibold), color: Theme.muted)
    private var rootItem: FileItem?
    weak var workspace: Workspace?
    var onOpen: ((URL) -> Void)?
    var activeURL: URL? { didSet { refreshSelection() } }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.deep.cgColor
        outline.headerView = nil
        outline.backgroundColor = .clear
        outline.indentationPerLevel = 12
        outline.rowHeight = 24
        outline.intercellSpacing = NSSize(width: 0, height: 0)
        outline.selectionHighlightStyle = .none
        outline.floatsGroupRows = false
        outline.focusRingType = .none
        let column = NSTableColumn(identifier: .init("name"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.setAccessibilityLabel(L("Files"))
        scroll.documentView = outline
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 12, right: 0)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func load(_ workspace: Workspace) {
        self.workspace = workspace
        header.stringValue = workspace.kind.label
        rootItem = FileItem(node: FileNode(url: workspace.root, isDirectory: true), parent: nil)
        outline.reloadData()
        // 1 階層目のうち、ソースの入っていそうなフォルダは開いておく
        for item in rootItem?.children ?? [] where ["Sources", "App", workspace.name].contains(item.node.name) {
            outline.expandItem(item)
        }
    }

    /// 開いている枝を保ったまま読み直す
    func reload() {
        guard let rootItem else { return }
        var expanded = Set<URL>()
        func collect(_ item: FileItem) {
            for child in item.loadedChildren where outline.isItemExpanded(child) {
                expanded.insert(child.node.url)
                collect(child)
            }
        }
        collect(rootItem)
        rootItem.invalidate()
        outline.reloadData()
        func restore(_ item: FileItem) {
            for child in item.children where expanded.contains(child.node.url) {
                outline.expandItem(child)
                restore(child)
            }
        }
        restore(rootItem)
        refreshSelection()
    }

    func refreshStatus() {
        outline.enumerateAvailableRowViews { rowView, _ in
            (rowView.view(atColumn: 0) as? FileCell)?.needsDisplay = true
        }
    }

    private func refreshSelection() {
        outline.enumerateAvailableRowViews { rowView, row in
            guard let item = outline.item(atRow: row) as? FileItem else { return }
            (rowView as? FileRowView)?.isActive = item.node.url.standardizedFileURL == activeURL?.standardizedFileURL
        }
    }

    /// 開いたファイルの位置まで枝を開いて見せる
    func reveal(_ url: URL) {
        guard let rootItem, let workspace else { return }
        let relative = workspace.relativePath(url).split(separator: "/").map(String.init)
        var current = rootItem
        for component in relative.dropLast() {
            guard let next = current.children.first(where: { $0.node.name == component }) else { break }
            outline.expandItem(next)
            current = next
        }
        if let target = current.children.first(where: { $0.node.name == relative.last }) {
            let row = outline.row(forItem: target)
            if row >= 0 { outline.scrollRowToVisible(row) }
        }
        activeURL = url
    }

    @objc private func clicked() {
        guard let item = outline.item(atRow: outline.clickedRow) as? FileItem else { return }
        if item.node.isDirectory {
            if outline.isItemExpanded(item) {
                outline.animator().collapseItem(item)
            } else {
                outline.animator().expandItem(item)
            }
        } else {
            onOpen?(item.node.url)
        }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        ((item as? FileItem) ?? rootItem)?.children.count ?? 0
    }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? FileItem) ?? rootItem)!.children[index]
    }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? FileItem)?.node.isDirectory ?? false
    }
    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let row = FileRowView()
        row.isActive = (item as? FileItem)?.node.url.standardizedFileURL == activeURL?.standardizedFileURL
        return row
    }
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let cell = FileCell()
        cell.item = item as? FileItem
        cell.sidebar = self
        return cell
    }
    func outlineViewItemDidExpand(_ notification: Notification) { refreshStatus() }

    func status(for item: FileItem) -> GitInfo.Change? {
        guard let workspace else { return nil }
        let relative = workspace.relativePath(item.node.url)
        if item.node.isDirectory {
            let prefix = relative + "/"
            return workspace.gitStatus.keys.contains { $0.hasPrefix(prefix) } ? .modified : nil
        }
        return workspace.gitStatus[relative]
    }

    func hasErrors(_ item: FileItem) -> Bool {
        guard let document = workspace?.document(for: item.node.url) else { return false }
        return document.diagnostics.contains { $0.severity == .error } || document.buildIssues.contains { $0.severity == .error }
    }
}
