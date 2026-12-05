import AppKit
import ApusCore

/// ファイルツリー。展開されたフォルダだけを読み、新規作成・名前変更・削除・Claude 添付もここから行える
final class SidebarView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let outline = NSOutlineView()
    let scroll = NSScrollView()
    private let header = label("", font: Theme.ui(11, .semibold), color: Theme.muted)
    private let newFileButton = FlatButton("", symbol: "doc.badge.plus")
    private let newFolderButton = FlatButton("", symbol: "folder.badge.plus")
    private var rootItem: FileItem?
    weak var workspace: Workspace?
    var onOpen: ((URL) -> Void)?
    var onAttachToClaude: ((URL) -> Void)?
    var onStatusMessage: ((String) -> Void)?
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

        let contextMenu = NSMenu()
        contextMenu.delegate = self
        outline.menu = contextMenu

        scroll.documentView = outline
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 12, right: 0)
        scroll.translatesAutoresizingMaskIntoConstraints = false

        newFileButton.toolTip = L("New Swift File…")
        newFileButton.onClick = { [weak self] in self?.promptNewFile(in: self?.defaultCreationDirectory()) }
        newFolderButton.toolTip = L("New Folder…")
        newFolderButton.onClick = { [weak self] in self?.promptNewFolder(in: self?.defaultCreationDirectory()) }

        let headerActions = NSStackView(views: [newFileButton, newFolderButton])
        headerActions.spacing = 0
        headerActions.translatesAutoresizingMaskIntoConstraints = false

        addSubview(header)
        addSubview(headerActions)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(lessThanOrEqualTo: headerActions.leadingAnchor, constant: -6),
            headerActions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            headerActions.centerYAnchor.constraint(equalTo: header.centerYAnchor),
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

    // MARK: Context Menu & File Operations

    private var contextItem: FileItem?

    private func defaultCreationDirectory() -> URL? {
        if let activeURL {
            return activeURL.deletingLastPathComponent()
        }
        return workspace?.root
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard workspace != nil else { return }
        let row = outline.clickedRow
        let item = row >= 0 ? outline.item(atRow: row) as? FileItem : nil
        contextItem = item

        func add(_ title: String, _ action: Selector) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            menu.addItem(entry)
        }

        add(L("New Swift File…"), #selector(menuNewFile))
        add(L("New Folder…"), #selector(menuNewFolder))
        if let item {
            menu.addItem(.separator())
            if !item.node.isDirectory {
                add(L("Add to Claude Context"), #selector(menuAttachClaude))
                add(L("Duplicate"), #selector(menuDuplicate))
            }
            add(L("Rename…"), #selector(menuRename))
            add(L("Copy Relative Path"), #selector(menuCopyPath))
            add(L("Reveal in Finder"), #selector(menuRevealInFinder))
            menu.addItem(.separator())
            add(L("Move to Trash…"), #selector(menuTrash))
        }
    }

    private func targetDirectoryForContext() -> URL? {
        if let item = contextItem {
            return item.node.isDirectory ? item.node.url : item.node.url.deletingLastPathComponent()
        }
        return workspace?.root
    }

    @objc private func menuNewFile() { promptNewFile(in: targetDirectoryForContext()) }
    @objc private func menuNewFolder() { promptNewFolder(in: targetDirectoryForContext()) }

    @objc private func menuAttachClaude() {
        guard let url = contextItem?.node.url else { return }
        onAttachToClaude?(url)
    }

    @objc private func menuCopyPath() {
        guard let url = contextItem?.node.url, let workspace else { return }
        let relative = workspace.relativePath(url)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(relative, forType: .string)
        onStatusMessage?(L("Copied {0}", relative))
    }

    @objc private func menuRevealInFinder() {
        guard let url = contextItem?.node.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func menuDuplicate() {
        guard let url = contextItem?.node.url, !url.hasDirectoryPath else { return }
        let dir = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var index = 1
        var dest: URL
        repeat {
            let suffix = index == 1 ? "Copy" : "Copy\(index)"
            let name = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            dest = dir.appendingPathComponent(name)
            index += 1
        } while FileManager.default.fileExists(atPath: dest.path)
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            workspace?.refreshFileList()
            reload()
            onOpen?(dest)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func menuRename() {
        guard let item = contextItem, let window else { return }
        let url = item.node.url
        let alert = NSAlert()
        alert.messageText = L("Rename")
        alert.informativeText = L("Enter a new name for {0}:", url.lastPathComponent)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = url.lastPathComponent
        alert.accessoryView = field
        alert.addButton(withTitle: L("Rename"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard response == .alertFirstButtonReturn, !name.isEmpty, name != url.lastPathComponent else { return }
            let dest = url.deletingLastPathComponent().appendingPathComponent(name)
            do {
                try FileManager.default.moveItem(at: url, to: dest)
                self?.workspace?.refreshFileList()
                self?.reload()
                if !item.node.isDirectory { self?.onOpen?(dest) }
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    @objc private func menuTrash() {
        guard let item = contextItem, let window else { return }
        let url = item.node.url
        let alert = NSAlert()
        alert.messageText = L("Move {0} to Trash?", url.lastPathComponent)
        alert.informativeText = L("You can restore it later from the Trash.")
        alert.addButton(withTitle: L("Move to Trash"))
        alert.addButton(withTitle: L("Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                self?.workspace?.refreshFileList()
                self?.reload()
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    func promptNewFile(in directory: URL?) {
        guard let dir = directory ?? workspace?.root, let window else { return }
        let relativeDir = workspace?.relativePath(dir) ?? dir.lastPathComponent
        let alert = NSAlert()
        alert.messageText = L("New Swift File")
        alert.informativeText = L("Create in {0}:", relativeDir == workspace?.root.path ? "/" : relativeDir)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "ViewModel.swift"
        alert.accessoryView = field
        alert.addButton(withTitle: L("Create"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            var name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard response == .alertFirstButtonReturn, !name.isEmpty else { return }
            if !name.contains(".") { name += ".swift" }
            let target = dir.appendingPathComponent(name)
            let initialContent = target.pathExtension == "swift" ? "import Foundation\n\n" : ""
            do {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: target.path) {
                    try initialContent.write(to: target, atomically: true, encoding: .utf8)
                }
                self?.workspace?.refreshFileList()
                self?.reload()
                self?.onOpen?(target)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    func promptNewFolder(in directory: URL?) {
        guard let dir = directory ?? workspace?.root, let window else { return }
        let relativeDir = workspace?.relativePath(dir) ?? dir.lastPathComponent
        let alert = NSAlert()
        alert.messageText = L("New Folder")
        alert.informativeText = L("Create in {0}:", relativeDir == workspace?.root.path ? "/" : relativeDir)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Models"
        alert.accessoryView = field
        alert.addButton(withTitle: L("Create"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard response == .alertFirstButtonReturn, !name.isEmpty else { return }
            let target = dir.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                self?.workspace?.refreshFileList()
                self?.reload()
            } catch {
                NSAlert(error: error).runModal()
            }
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
