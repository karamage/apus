import AppKit
import ApusCore

/// ウィンドウ上端の細い地平線。アプリでいちばん目立たせる場所はここだけ。
/// 何かが進んでいる間（Claude が考えている、ビルドしている）は、光の点がアマツバメのように滑っていく
final class HorizonView: NSView {
    enum Mode: Equatable { case idle, working(NSColor), success, failure }

    private let base = CAGradientLayer()
    private let comet = CAGradientLayer()
    private let glow = CALayer()
    private(set) var mode: Mode = .idle

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        base.startPoint = CGPoint(x: 0, y: 0.5)
        base.endPoint = CGPoint(x: 1, y: 0.5)
        setBaseColors(intensity: 1)
        layer?.addSublayer(base)

        comet.startPoint = CGPoint(x: 0, y: 0.5)
        comet.endPoint = CGPoint(x: 1, y: 0.5)
        comet.opacity = 0
        layer?.addSublayer(comet)

        glow.opacity = 0
        glow.shadowOpacity = 1
        glow.shadowRadius = 6
        glow.shadowOffset = .zero
        layer?.addSublayer(glow)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setBaseColors(intensity: CGFloat) {
        // 地平線は中央より少し右で明るい。日の沈んだ方角
        base.colors = [
            Theme.sky.withAlphaComponent(0.05 * intensity).cgColor,
            Theme.sky.withAlphaComponent(0.22 * intensity).cgColor,
            Theme.dawn.withAlphaComponent(0.55 * intensity).cgColor,
            Theme.dawn.withAlphaComponent(0.08 * intensity).cgColor,
        ]
        base.locations = [0, 0.42, 0.68, 1]
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.frame = bounds
        comet.frame = NSRect(x: -220, y: 0, width: 220, height: bounds.height)
        glow.frame = NSRect(x: -40, y: 0, width: 40, height: bounds.height)
        CATransaction.commit()
        if case .working = mode { restartFlight() }
    }

    func set(_ newMode: Mode) {
        guard newMode != mode else { return }
        mode = newMode
        switch newMode {
        case .idle:
            stopFlight()
        case .working(let color):
            comet.colors = [
                color.withAlphaComponent(0).cgColor, color.withAlphaComponent(0.35).cgColor,
                color.withAlphaComponent(1).cgColor, NSColor.white.withAlphaComponent(0.95).cgColor,
            ]
            comet.locations = [0, 0.55, 0.94, 1]
            glow.backgroundColor = color.cgColor
            glow.shadowColor = color.cgColor
            restartFlight()
        case .success:
            stopFlight()
            sweep(Theme.dawn)
        case .failure:
            stopFlight()
            sweep(Theme.error)
        }
    }

    private func restartFlight() {
        comet.removeAllAnimations()
        glow.removeAllAnimations()
        comet.opacity = 1
        glow.opacity = Theme.reduceMotion ? 0 : 0.8
        guard bounds.width > 0 else { return }
        if Theme.reduceMotion {
            // 動きを減らす設定では、光跡を中央に止めて明るさだけで示す
            comet.position = CGPoint(x: bounds.midX, y: bounds.midY)
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.4
            pulse.toValue = 1
            pulse.duration = 1.2
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            comet.add(pulse, forKey: "pulse")
            return
        }
        // 一定速度ではなく、羽ばたいて滑空するような緩急をつける
        let flight = CAKeyframeAnimation(keyPath: "position.x")
        let w = bounds.width
        flight.values = [-110, w * 0.18, w * 0.52, w * 0.78, w + 110]
        flight.keyTimes = [0, 0.18, 0.5, 0.74, 1]
        flight.timingFunctions = [
            CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(controlPoints: 0.3, 0.6, 0.4, 1),
            CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeIn),
        ]
        flight.duration = 2.4
        flight.repeatCount = .infinity
        comet.add(flight, forKey: "flight")
        let glowFlight = flight.copy() as! CAKeyframeAnimation
        glowFlight.values = [-20, w * 0.18 + 90, w * 0.52 + 90, w * 0.78 + 90, w + 200]
        glow.add(glowFlight, forKey: "flight")
    }

    private func stopFlight() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.35)
        comet.opacity = 0
        glow.opacity = 0
        CATransaction.commit()
        comet.removeAnimation(forKey: "flight")
        comet.removeAnimation(forKey: "pulse")
        glow.removeAllAnimations()
    }

    /// 終わったことを、線全体が一度だけ明るくなって伝える
    private func sweep(_ color: NSColor) {
        let flashLayer = CALayer()
        flashLayer.frame = bounds
        flashLayer.backgroundColor = color.cgColor
        flashLayer.opacity = 0
        layer?.addSublayer(flashLayer)
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [0, 0.9, 0]
        animation.keyTimes = [0, 0.15, 1]
        animation.duration = Theme.reduceMotion ? 0.6 : 1.4
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            flashLayer.removeFromSuperlayer()
            if self?.mode == .success || self?.mode == .failure { self?.mode = .idle }
        }
        flashLayer.add(animation, forKey: "sweep")
        CATransaction.commit()
    }
}

/// ウィンドウ最上段。信号機ボタンの右にプロジェクト名、右端に実行の操作を置く
final class TitleStrip: NSView {
    let projectLabel = label("", font: Theme.ui(12.5, .semibold), color: Theme.text)
    let pathLabel = label("", font: Theme.ui(12), color: Theme.muted)
    let stack = NSStackView()
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.deep.cgColor
        let titleRow = NSStackView(views: [projectLabel, pathLabel])
        titleRow.spacing = 14
        titleRow.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleRow)
        addSubview(stack)
        let rule = RuleView()
        addSubview(rule)
        NSLayoutConstraint.activate([
            titleRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 84),
            titleRow.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleRow.trailingAnchor.constraint(lessThanOrEqualTo: stack.leadingAnchor, constant: -16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            rule.bottomAnchor.constraint(equalTo: bottomAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1),
        ])
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseUp(with event: NSEvent) {
        // 標準のタイトルバーと同じく、ダブルクリックで拡大・しまう
        if event.clickCount == 2 { window?.performZoom(nil) }
    }
}

/// 最下段。ブランチ、問題の数、カーソル位置、そして今のメモリ使用量
final class StatusBar: NSView {
    var branch: String? { didSet { needsDisplay = true } }
    var problems: (errors: Int, warnings: Int) = (0, 0) { didSet { needsDisplay = true } }
    var position: String = "" { didSet { needsDisplay = true } }
    var lspState: Workspace.LSPState = .off { didSet { needsDisplay = true } }
    var activity: String = "" { didSet { needsDisplay = true } }
    var language: String = "" { didSet { needsDisplay = true } }
    var onProblemsClicked: (() -> Void)?
    private var memory: Double = 0
    private var timer: Timer?
    private var problemsRect = NSRect.zero
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.deep.cgColor
        memory = MemoryGauge.footprintMB()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let value = MemoryGauge.footprintMB()
            if abs(value - self.memory) >= 0.1 {
                self.memory = value
                self.needsDisplay = true
            }
        }
        timer?.tolerance = 1
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        Theme.deep.setFill()
        bounds.fill()
        Theme.rule.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        let font = Theme.ui(11)
        let muted: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Theme.muted]
        let y = (bounds.height - 14) / 2 + 0.5
        var x: CGFloat = 12

        func item(_ text: String, symbol: String? = nil, color: NSColor = Theme.muted) -> NSRect {
            let start = x
            if let symbol, let image = Theme.symbol(symbol, 10, .medium)?.tinted(color) {
                image.draw(in: NSRect(x: x, y: (bounds.height - image.size.height) / 2, width: image.size.width, height: image.size.height))
                x += image.size.width + 5
            }
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
            x += (text as NSString).size(withAttributes: attrs).width + 16
            return NSRect(x: start - 4, y: 0, width: x - start - 8, height: bounds.height)
        }

        if let branch { _ = item(branch, symbol: "arrow.triangle.branch") }
        let problemStart = x
        _ = item("\(problems.errors)", symbol: "xmark.octagon", color: problems.errors > 0 ? Theme.error : Theme.muted)
        x -= 10
        _ = item("\(problems.warnings)", symbol: "exclamationmark.triangle", color: problems.warnings > 0 ? Theme.warning : Theme.muted)
        problemsRect = NSRect(x: problemStart - 4, y: 0, width: x - problemStart, height: bounds.height)
        if !activity.isEmpty { _ = item(activity, color: Theme.text) }

        // 右から詰める
        var right = bounds.width - 12
        func rightItem(_ text: String, color: NSColor = Theme.muted, dot: NSColor? = nil) {
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let width = (text as NSString).size(withAttributes: attrs).width
            right -= width
            (text as NSString).draw(at: NSPoint(x: right, y: y), withAttributes: attrs)
            if let dot {
                right -= 10
                dot.setFill()
                NSBezierPath(ovalIn: NSRect(x: right, y: bounds.height / 2 - 2.5, width: 5, height: 5)).fill()
            }
            right -= 18
        }
        rightItem(String(format: "%.0f MB", memory), color: Theme.faint)
        if !language.isEmpty { rightItem(language) }
        switch lspState {
        case .ready: rightItem("sourcekit-lsp", dot: Theme.ok)
        case .starting: rightItem("sourcekit-lsp", dot: Theme.warning)
        case .unavailable: rightItem("no language server", color: Theme.faint, dot: Theme.faint)
        case .off: break
        }
        if !position.isEmpty { rightItem(position) }
        _ = muted
    }

    override func mouseDown(with event: NSEvent) {
        if problemsRect.contains(convert(event.locationInWindow, from: nil)) { onProblemsClicked?() }
    }
}

// MARK: - Sidebar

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
        outline.setAccessibilityLabel("Files")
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

final class FileRowView: NSTableRowView {
    var isActive = false { didSet { needsDisplay = true } }
    private var hovering = false { didSet { needsDisplay = true } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func drawSelection(in dirtyRect: NSRect) {}
    override func drawBackground(in dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 8, dy: 1)
        if isActive {
            Theme.sky.withAlphaComponent(0.13).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        } else if hovering {
            Theme.hover.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        }
    }
}

final class FileCell: NSView {
    var item: FileItem?
    weak var sidebar: SidebarView?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let item else { return }
        let node = item.node
        let status = sidebar?.status(for: item)
        let errors = sidebar?.hasErrors(item) ?? false
        let symbolName: String
        var iconColor = Theme.faint
        if node.isDirectory {
            symbolName = "folder"
        } else {
            switch node.url.pathExtension {
            case "swift":
                symbolName = "swift"
                iconColor = Theme.dawn.withAlphaComponent(0.8)
            case "md": symbolName = "text.alignleft"
            case "json", "plist", "yml", "yaml", "toml", "resolved": symbolName = "curlybraces"
            case "png", "jpg", "jpeg", "pdf", "svg", "xcassets": symbolName = "photo"
            case "xcodeproj", "xcworkspace": symbolName = "hammer"
            default: symbolName = "doc"
            }
        }
        if let image = Theme.symbol(symbolName, 11)?.tinted(iconColor) {
            image.draw(in: NSRect(x: 2, y: (bounds.height - image.size.height) / 2, width: image.size.width, height: image.size.height))
        }
        var color = node.isDirectory ? Theme.muted : Theme.text.withAlphaComponent(0.88)
        if errors { color = Theme.error } else if status == .untracked || status == .added { color = Theme.ok } else if status == .modified || status == .renamed { color = Theme.dawn }
        let attrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(12.5), .foregroundColor: color]
        let name = node.name as NSString
        let size = name.size(withAttributes: attrs)
        name.draw(
            with: NSRect(x: 20, y: (bounds.height - size.height) / 2, width: bounds.width - 40, height: size.height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
        if let status, !node.isDirectory {
            let mark = String(status.rawValue == "?" ? "U" : status.rawValue) as NSString
            let markAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(10, .medium), .foregroundColor: color.withAlphaComponent(0.8)]
            let markSize = mark.size(withAttributes: markAttrs)
            mark.draw(at: NSPoint(x: bounds.width - markSize.width - 16, y: (bounds.height - markSize.height) / 2), withAttributes: markAttrs)
        } else if node.isDirectory, status != nil {
            Theme.dawn.withAlphaComponent(0.7).setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.width - 21, y: bounds.height / 2 - 2, width: 4, height: 4)).fill()
        }
    }
}

// MARK: - Console

/// ビルドと実行の出力、それに拾った問題の一覧
final class ConsoleView: NSView {
    let textView = NSTextView()
    let scroll = NSScrollView()
    let titleLabel = label("Output", font: Theme.ui(11.5, .semibold), color: Theme.text)
    let detailLabel = label("", font: Theme.ui(11.5), color: Theme.muted)
    let actions = NSStackView()
    var onOpenIssue: ((BuildIssue) -> Void)?
    private(set) var issues: [BuildIssue] = []
    private var pendingLines: [(String, StreamingProcess.Stream)] = []
    private var flushScheduled = false
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.deep.cgColor
        let rule = RuleView()
        addSubview(rule)
        let header = NSStackView(views: [titleLabel, detailLabel])
        header.spacing = 10
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        actions.spacing = 2
        actions.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actions)

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 6)
        textView.font = Theme.mono(11.5)
        textView.textColor = Theme.muted
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.linkTextAttributes = [.foregroundColor: Theme.text, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        textView.delegate = self
        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            rule.topAnchor.constraint(equalTo: topAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.centerYAnchor.constraint(equalTo: topAnchor, constant: 17),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            actions.centerYAnchor.constraint(equalTo: topAnchor, constant: 17),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 32),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func begin(_ command: String) {
        issues = []
        pendingLines = []
        textView.textStorage?.setAttributedString(
            NSAttributedString(string: "$ \(command)\n", attributes: [.font: Theme.mono(11.5, .medium), .foregroundColor: Theme.text]))
        titleLabel.stringValue = "Output"
        detailLabel.stringValue = command
    }

    /// 出力はまとめて流し込む。1 行ずつ描くと大量のビルドログで固まる
    func append(_ line: String, stream: StreamingProcess.Stream) {
        if let issue = BuildOutputParser.parse(line: line), issue.severity != .information {
            if !issues.contains(issue) { issues.append(issue) }
        }
        pendingLines.append((line, stream))
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.flush() }
    }

    private func flush() {
        flushScheduled = false
        guard let storage = textView.textStorage, !pendingLines.isEmpty else { return }
        let atBottom = scroll.contentView.bounds.maxY >= textView.bounds.height - 30
        let chunk = NSMutableAttributedString()
        for (line, stream) in pendingLines {
            chunk.append(render(line, stream: stream))
        }
        pendingLines = []
        storage.beginEditing()
        storage.append(chunk)
        // 長すぎる出力は頭から捨てる
        if storage.length > 400_000 { storage.deleteCharacters(in: NSRange(location: 0, length: storage.length - 300_000)) }
        storage.endEditing()
        if atBottom { textView.scrollToEndOfDocument(nil) }
    }

    private func render(_ line: String, stream: StreamingProcess.Stream) -> NSAttributedString {
        let base: [NSAttributedString.Key: Any] = [.font: Theme.mono(11.5), .foregroundColor: stream == .stderr ? Theme.muted : Theme.text.withAlphaComponent(0.78)]
        guard let issue = BuildOutputParser.parse(line: line), let index = issues.firstIndex(of: issue) else {
            return NSAttributedString(string: line + "\n", attributes: base)
        }
        let color = Theme.severityColor(issue.severity)
        let text = NSMutableAttributedString(string: line + "\n", attributes: base)
        let file = (issue.path as NSString).lastPathComponent
        let location = "\(file):\(issue.line)"
        let display = NSMutableAttributedString(string: "", attributes: base)
        display.append(NSAttributedString(string: issue.severity == .error ? "● " : "▲ ", attributes: [.font: Theme.mono(10), .foregroundColor: color]))
        display.append(NSAttributedString(string: location, attributes: [.font: Theme.mono(11.5, .medium), .foregroundColor: color, .link: URL(string: "apus-issue:\(index)")!]))
        display.append(NSAttributedString(string: "  " + issue.message + "\n", attributes: [.font: Theme.mono(11.5), .foregroundColor: Theme.text]))
        _ = text
        return display
    }

    func finish(code: Int32, duration: TimeInterval) {
        flush()
        let errors = issues.filter { $0.severity == .error }.count
        let warnings = issues.filter { $0.severity == .warning }.count
        let seconds = String(format: "%.1fs", duration)
        let summary: String
        if code == 0 {
            summary = warnings > 0 ? "Succeeded in \(seconds) with \(warnings) warning\(warnings == 1 ? "" : "s")" : "Succeeded in \(seconds)"
        } else if code == 15 || code == -15 {
            summary = "Stopped"
        } else {
            summary = errors > 0 ? "Failed with \(errors) error\(errors == 1 ? "" : "s") in \(seconds)" : "Exited with code \(code) after \(seconds)"
        }
        textView.textStorage?.append(
            NSAttributedString(string: "\n" + summary + "\n", attributes: [.font: Theme.ui(12, .medium), .foregroundColor: code == 0 ? Theme.ok : Theme.error]))
        textView.scrollToEndOfDocument(nil)
        detailLabel.stringValue = summary
    }

    func setActions(_ buttons: [NSView]) {
        actions.arrangedSubviews.forEach { $0.removeFromSuperview() }
        buttons.forEach { actions.addArrangedSubview($0) }
    }
}

extension ConsoleView: NSTextViewDelegate {
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = link as? URL, url.scheme == "apus-issue", let index = Int(url.absoluteString.dropFirst("apus-issue:".count)),
            issues.indices.contains(index)
        else { return false }
        onOpenIssue?(issues[index])
        return true
    }
}
