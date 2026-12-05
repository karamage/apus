import AppKit
import ApusCore

/// 最下段。ブランチ、問題の数、カーソル位置、そして今のメモリ使用量
final class StatusBar: NSView {
    var branch: String? { didSet { needsDisplay = true } }
    var problems: (errors: Int, warnings: Int) = (0, 0) { didSet { needsDisplay = true } }
    var position: String = "" { didSet { needsDisplay = true } }
    var lspState: Workspace.LSPState = .off { didSet { needsDisplay = true } }
    var activity: String = "" { didSet { needsDisplay = true } }
    var language: String = "" { didSet { needsDisplay = true } }
    /// Vim のモード（NORMAL など）と入力途中のキー。Vim を使っていなければ空
    var vim: (text: String, active: Bool) = ("", false) { didSet { needsDisplay = true } }
    var onProblemsClicked: (() -> Void)?
    var onBranchClicked: (() -> Void)?
    private var memory: Double = 0
    private var timer: Timer?
    private var problemsRect = NSRect.zero
    private var branchRect = NSRect.zero
    /// ブランチ名の横に出す変更ファイルの数
    var changeCount = 0 { didSet { if oldValue != changeCount { needsDisplay = true } } }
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

        branchRect = .zero
        if let branch {
            branchRect = item(changeCount > 0 ? branch + "  ●\(changeCount)" : branch, symbol: "arrow.triangle.branch")
        }
        let problemStart = x
        _ = item("\(problems.errors)", symbol: "xmark.octagon", color: problems.errors > 0 ? Theme.error : Theme.muted)
        x -= 10
        _ = item("\(problems.warnings)", symbol: "exclamationmark.triangle", color: problems.warnings > 0 ? Theme.warning : Theme.muted)
        problemsRect = NSRect(x: problemStart - 4, y: 0, width: x - problemStart, height: bounds.height)
        if !vim.text.isEmpty { _ = item(vim.text, color: vim.active ? Theme.text : Theme.muted) }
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
        case .unavailable: rightItem(L("no language server"), color: Theme.faint, dot: Theme.faint)
        case .off: break
        }
        if !position.isEmpty { rightItem(position) }
        _ = muted
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if problemsRect.contains(point) { onProblemsClicked?() }
        if branchRect.contains(point) { onBranchClicked?() }
    }
}
