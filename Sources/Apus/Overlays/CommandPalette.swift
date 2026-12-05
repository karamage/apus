import AppKit
import ApusCore

struct PaletteCommand {
    var title: String
    /// 英語の名前。日本語 UI でも英字で打って探せるように残す
    var english: String
    var key: String
    var action: () -> Void

    init(_ english: String, _ japanese: String, key: String, action: @escaping () -> Void) {
        self.title = L(english, japanese)
        self.english = english
        self.key = key
        self.action = action
    }
}

/// ⌘P でファイル、⇧⌘P（または >）でコマンド、⇧⌘O（または @）でシンボル、: で行番号へ
final class CommandPalette: OverlayView, NSTextFieldDelegate {
    enum Mode { case files, commands, symbols }

    private let field = NSTextField()
    private let contextLabel = label("", font: Theme.mono(11.5), color: Theme.faint)
    private let list = PaletteList()
    private let scroll = NSScrollView()
    private var listHeight: NSLayoutConstraint!
    var files: [String] = []
    var recent: [String] = []
    var commands: [PaletteCommand] = []
    var symbols: [SwiftSymbol] = []
    var activeFileName: String = ""
    var onOpenFile: ((String) -> Void)?
    var onGoToLine: ((Int) -> Void)?

    init(mode: Mode) {
        super.init(frame: .zero)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.ui(16)
        field.textColor = Theme.text
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        let placeholder: String
        switch mode {
        case .files: placeholder = L("Go to file   ( > commands, @ symbols, : line )")
        case .commands: placeholder = L("Run a command")
        case .symbols: placeholder = L("Go to symbol in file")
        }
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.font: Theme.serifItalic(16), .foregroundColor: Theme.faint])
        if mode == .commands { field.stringValue = "> " }
        if mode == .symbols { field.stringValue = "@ " }
        card.addSubview(field)
        contextLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        card.addSubview(contextLabel)
        let rule = RuleView()
        card.addSubview(rule)
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(scroll)
        list.onPick = { [weak self] index in self?.pick(index) }
        listHeight = scroll.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: 72),
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.widthAnchor.constraint(equalToConstant: 620),
            field.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            field.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            field.trailingAnchor.constraint(equalTo: contextLabel.leadingAnchor, constant: -10),
            contextLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            contextLabel.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            rule.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            rule.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -6),
            listHeight,
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func present(in parent: NSView) {
        super.present(in: parent)
        refresh()
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(moveDown(_:)): list.move(1); return true
        case #selector(moveUp(_:)): list.move(-1); return true
        case #selector(insertNewline(_:)): pick(list.selected); return true
        case #selector(cancelOperation(_:)): dismiss(); return true
        default: return false
        }
    }

    /// 表示名で探し、当たらなかったコマンドは英語名でも探す。英語名で当たったものは強調しない
    private func rankCommands(_ query: String) -> [(PaletteCommand, FuzzyMatch)] {
        var ranked = Fuzzy.rank(query, commands) { $0.title }.map { ($0.item, $0.match) }
        let found = Set(ranked.map(\.0.title))
        let rest = commands.filter { !found.contains($0.title) && $0.english != $0.title }
        ranked += Fuzzy.rank(query, rest) { $0.english }.map { ($0.item, FuzzyMatch(score: $0.match.score, positions: [])) }
        return ranked.sorted { $0.1.score > $1.1.score }
    }

    private func refresh() {
        let query = field.stringValue
        contextLabel.stringValue = query.hasPrefix("@") ? activeFileName : ""
        if query.hasPrefix(">") {
            let q = query.dropFirst().trimmingCharacters(in: .whitespaces)
            let ranked = q.isEmpty ? commands.map { ($0, FuzzyMatch(score: 0, positions: [])) } : rankCommands(q)
            list.rows = ranked.map { PaletteList.Row(title: $0.0.title, detail: "", key: $0.0.key, positions: $0.1.positions, positionsInDetail: false) }
            list.payload = ranked.map { $0.0 }
        } else if query.hasPrefix("@") {
            let q = query.dropFirst().trimmingCharacters(in: .whitespaces)
            let ranked: [(SwiftSymbol, FuzzyMatch)]
            if q.isEmpty {
                ranked = symbols.map { ($0, FuzzyMatch(score: 0, positions: [])) }
            } else {
                ranked = Fuzzy.rank(q, symbols, limit: 80) { $0.qualifiedName }.map { ($0.item, $0.match) }
            }
            list.rows = ranked.map { symbol, match in
                let positions = q.isEmpty ? [] : (Fuzzy.match(q, in: symbol.name)?.positions ?? [])
                return PaletteList.Row(
                    title: symbol.name,
                    detail: symbol.container ?? "",
                    key: ":\(symbol.line + 1)",
                    positions: positions,
                    positionsInDetail: false,
                    badge: (symbol.kind.badge, Self.badgeColor(for: symbol.kind))
                )
            }
            list.payload = ranked.map { $0.0.line + 1 }
            if list.rows.isEmpty {
                list.rows = [PaletteList.Row(title: L("No symbols in current file"), detail: "", key: "", positions: [], positionsInDetail: false)]
                list.payload = []
            }
        } else if query.hasPrefix(":") {
            let number = Int(query.dropFirst().trimmingCharacters(in: .whitespaces))
            list.rows = [PaletteList.Row(title: number.map { L("Go to line {0}", $0) } ?? L("Type a line number"), detail: "", key: "⏎", positions: [], positionsInDetail: false)]
            list.payload = [number as Any]
        } else {
            let source: [String]
            let ranked: [(String, FuzzyMatch)]
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                source = recent.filter { files.contains($0) } + files.filter { !recent.contains($0) }
                ranked = source.prefix(60).map { ($0, FuzzyMatch(score: 0, positions: [])) }
            } else {
                ranked = Fuzzy.rank(query, files, limit: 60) { $0 }.map { ($0.item, $0.match) }
            }
            list.rows = ranked.map { path, match in
                let name = (path as NSString).lastPathComponent
                let directory = (path as NSString).deletingLastPathComponent
                let nameStart = path.utf16.count - name.utf16.count
                let positions = match.positions.filter { $0 >= nameStart }.map { $0 - nameStart }
                return PaletteList.Row(title: name, detail: directory, key: "", positions: positions, positionsInDetail: false)
            }
            list.payload = ranked.map { $0.0 }
        }
        list.selected = 0
        let height = min(CGFloat(list.rows.count), 10) * PaletteList.rowHeight
        listHeight.constant = height
        list.frame = NSRect(x: 0, y: 0, width: 620, height: CGFloat(list.rows.count) * PaletteList.rowHeight)
        list.needsDisplay = true
    }

    private static func badgeColor(for kind: SwiftSymbol.Kind) -> NSColor {
        switch kind {
        case .struct, .class, .actor, .enum, .protocol, .typealias: return Theme.color(for: .typeName)
        case .extension: return Theme.dawn
        case .function, .initializer: return Theme.color(for: .function)
        case .property: return Theme.color(for: .property)
        case .case: return Theme.color(for: .literal)
        }
    }

    private func pick(_ index: Int) {
        guard list.payload.indices.contains(index) else { return }
        let value = list.payload[index]
        dismiss()
        if let command = value as? PaletteCommand {
            command.action()
        } else if let path = value as? String {
            onOpenFile?(path)
        } else if let line = value as? Int {
            onGoToLine?(line)
        }
    }
}

final class PaletteList: NSView {
    struct Row {
        var title: String
        var detail: String
        var key: String
        var positions: [Int]
        var positionsInDetail: Bool
        var badge: (String, NSColor)? = nil
    }
    static let rowHeight: CGFloat = 32
    var rows: [Row] = []
    var payload: [Any] = []
    var selected = 0 { didSet { needsDisplay = true } }
    var onPick: ((Int) -> Void)?
    override var isFlipped: Bool { true }

    func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        selected = max(0, min(rows.count - 1, selected + delta))
        scrollToVisible(NSRect(x: 0, y: CGFloat(selected) * Self.rowHeight, width: bounds.width, height: Self.rowHeight))
    }

    override func draw(_ dirtyRect: NSRect) {
        let first = max(0, Int(dirtyRect.minY / Self.rowHeight))
        let last = min(rows.count, Int(dirtyRect.maxY / Self.rowHeight) + 1)
        guard first < last else { return }
        for index in first..<last {
            let row = rows[index]
            let rect = NSRect(x: 6, y: CGFloat(index) * Self.rowHeight, width: bounds.width - 12, height: Self.rowHeight)
            if index == selected {
                Theme.sky.withAlphaComponent(0.14).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            }
            var textX = rect.minX + 12
            if let (glyph, color) = row.badge {
                let badgeRect = NSRect(x: textX, y: rect.minY + (Self.rowHeight - 17) / 2, width: 17, height: 17)
                color.withAlphaComponent(0.16).setFill()
                NSBezierPath(roundedRect: badgeRect, xRadius: 4, yRadius: 4).fill()
                let badgeAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(9.5, .bold), .foregroundColor: color]
                let glyphSize = (glyph as NSString).size(withAttributes: badgeAttrs)
                (glyph as NSString).draw(at: NSPoint(x: badgeRect.midX - glyphSize.width / 2, y: badgeRect.midY - glyphSize.height / 2), withAttributes: badgeAttrs)
                textX += 25
            }
            let title = NSMutableAttributedString(string: row.title, attributes: [.font: Theme.ui(13.5), .foregroundColor: Theme.text])
            for p in row.positions where p < row.title.utf16.count {
                title.addAttributes([.foregroundColor: Theme.dawn, .font: Theme.ui(13.5, .semibold)], range: NSRange(location: p, length: 1))
            }
            let y = rect.minY + (Self.rowHeight - 17) / 2
            title.draw(at: NSPoint(x: textX, y: y))
            let titleWidth = title.size().width
            if !row.detail.isEmpty {
                let detailAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12), .foregroundColor: Theme.faint]
                let detailX = textX + titleWidth + 10
                let available = rect.maxX - detailX - (row.key.isEmpty ? 16 : 64)
                if available > 24 {
                    (row.detail as NSString).draw(
                        with: NSRect(x: detailX, y: y + 1.5, width: available, height: 16),
                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: detailAttrs)
                }
            }
            if !row.key.isEmpty {
                let keyAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(11.5), .foregroundColor: Theme.muted]
                let size = (row.key as NSString).size(withAttributes: keyAttrs)
                (row.key as NSString).draw(at: NSPoint(x: rect.maxX - size.width - 12, y: y + 1), withAttributes: keyAttrs)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = Int(point.y / Self.rowHeight)
        if rows.indices.contains(index) { onPick?(index) }
    }
}
