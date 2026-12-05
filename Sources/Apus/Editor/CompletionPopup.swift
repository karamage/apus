import AppKit
import ApusCore

/// 補完候補。エディタの子ウィンドウとして出し、キー操作はエディタから受ける
final class CompletionPopup: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    weak var editor: EditorView?
    private var panel: NSPanel?
    private let table = NSTableView()
    private var all: [CompletionItem] = []
    private var shown: [(item: CompletionItem, match: FuzzyMatch)] = []
    private var query = ""
    var isVisible: Bool { panel?.isVisible == true }

    func present(items: [CompletionItem], prefix: String, in editor: EditorView) {
        all = items
        filter(with: prefix)
    }

    func filter(with prefix: String) {
        query = prefix
        if prefix.isEmpty {
            shown = all.prefix(200).map { ($0, FuzzyMatch(score: 0, positions: [])) }
        } else {
            shown = Fuzzy.rank(prefix, all, limit: 200) { $0.filterText }
        }
        guard !shown.isEmpty else {
            hide()
            return
        }
        showPanel()
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        table.scrollRowToVisible(0)
    }

    private func showPanel() {
        debugLog("showPanel shown=\(shown.count) window=\(editor?.window != nil)")
        guard let editor, let window = editor.window else { return }
        if panel == nil { buildPanel() }
        guard let panel else { return }
        // 打ちかけの語の頭に、候補の文字の頭を揃える
        let caret = editor.textView.selectedRange().location
        let wordStart = max(0, caret - (query as NSString).length)
        let caretRect = editor.textView.firstRect(forCharacterRange: NSRange(location: wordStart, length: 0), actualRange: nil)
        let rows = min(shown.count, 9)
        let height = CGFloat(rows) * 26 + 10
        let width: CGFloat = 460
        var origin = NSPoint(x: caretRect.minX - 36, y: caretRect.minY - height - 2)
        if origin.y < (window.screen?.visibleFrame.minY ?? 0) { origin.y = caretRect.maxY + 4 }
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    private func buildPanel() {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        let surface = SurfaceView(Theme.raised)
        surface.layer?.cornerRadius = 8
        surface.layer?.borderWidth = 1
        surface.layer?.borderColor = Theme.rule.cgColor
        surface.layer?.masksToBounds = true
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = 26
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.addTableColumn(NSTableColumn(identifier: .init("c")))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        scroll.documentView = table
        surface.addSubview(scroll)
        scroll.pin(to: surface, insets: NSEdgeInsets(top: 5, left: 0, bottom: 5, right: 0))
        panel.contentView = surface
        self.panel = panel
    }

    @objc private func doubleClicked() { accept() }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func move(_ delta: Int) {
        guard !shown.isEmpty else { return }
        let row = max(0, min(shown.count - 1, table.selectedRow + delta))
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func accept() {
        let row = table.selectedRow
        guard shown.indices.contains(row) else { return hide() }
        let item = shown[row].item
        hide()
        editor?.insertCompletion(item)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { CompletionRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = CompletionCell()
        cell.entry = shown[row]
        cell.query = query
        return cell
    }
}

private final class CompletionRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {}
    override func drawBackground(in dirtyRect: NSRect) {
        if isSelected {
            Theme.sky.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
    }
    override var isSelected: Bool { didSet { needsDisplay = true } }
}

private final class CompletionCell: NSView {
    var entry: (item: CompletionItem, match: FuzzyMatch)?
    var query = ""
    override func draw(_ dirtyRect: NSRect) {
        guard let entry else { return }
        let item = entry.item
        let (glyph, color) = Self.badge(item.kind)
        let badgeRect = NSRect(x: 12, y: (bounds.height - 16) / 2, width: 16, height: 16)
        color.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 4, yRadius: 4).fill()
        let badgeAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(9.5, .bold), .foregroundColor: color]
        let glyphSize = (glyph as NSString).size(withAttributes: badgeAttrs)
        (glyph as NSString).draw(at: NSPoint(x: badgeRect.midX - glyphSize.width / 2, y: badgeRect.midY - glyphSize.height / 2), withAttributes: badgeAttrs)

        let labelText = NSMutableAttributedString(string: item.label, attributes: [.font: Theme.mono(12), .foregroundColor: Theme.text])
        let labelUTF16 = item.label.utf16.count
        // 一致位置は filterText に対するもの。label と違うときは label で測り直す
        let positions = item.filterText == item.label ? entry.match.positions : (Fuzzy.match(query, in: item.label)?.positions ?? [])
        do {
            for position in positions where position < labelUTF16 {
                labelText.addAttributes([.foregroundColor: Theme.dawn, .font: Theme.mono(12, .semibold)], range: NSRange(location: position, length: 1))
            }
        }
        let detailAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(11), .foregroundColor: Theme.faint]
        let detailWidth = min(150, (item.detail as NSString).size(withAttributes: detailAttrs).width)
        let labelRect = NSRect(x: 36, y: (bounds.height - 16) / 2, width: bounds.width - 36 - detailWidth - 24, height: 16)
        labelText.draw(with: labelRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        (item.detail as NSString).draw(
            with: NSRect(x: bounds.width - detailWidth - 14, y: (bounds.height - 15) / 2, width: detailWidth, height: 15),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: detailAttrs)
    }

    static func badge(_ kind: CompletionItem.Kind) -> (String, NSColor) {
        switch kind {
        case .method, .function, .constructor: return ("ƒ", Theme.color(for: .function))
        case .variable, .field, .property: return ("v", Theme.color(for: .property))
        case .class, .struct, .interface, .enum, .typeParameter: return ("T", Theme.color(for: .typeName))
        case .keyword: return ("k", Theme.color(for: .keyword))
        case .enumMember, .constant, .value: return ("c", Theme.color(for: .literal))
        case .module: return ("m", Theme.color(for: .attribute))
        case .snippet: return ("{}", Theme.dawn)
        default: return ("·", Theme.muted)
        }
    }
}
