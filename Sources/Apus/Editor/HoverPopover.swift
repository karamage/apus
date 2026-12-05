import AppKit
import ApusCore

/// シンボルの型・ドキュメントや診断の全文を見せる浮き窓（ホバー / ⌃⌘?）
final class HoverPopover: NSObject, NSTextViewDelegate {
    private var panel: NSPanel?
    private let textView = NSTextView()
    private let scroll = NSScrollView()
    private var anchorRange: NSRange?
    var onFixDiagnostic: ((String, Int) -> Void)?
    var isVisible: Bool { panel?.isVisible == true }

    func show(
        markdown: String,
        diagnostic: (severity: DiagnosticSeverity, message: String, line: Int)? = nil,
        at screenRect: NSRect,
        in window: NSWindow,
        range: NSRange? = nil
    ) {
        anchorRange = range
        if panel == nil { buildPanel() }
        guard let panel else { return }

        let content = NSMutableAttributedString()
        if let diagnostic {
            let color = Theme.severityColor(diagnostic.severity)
            let style = NSMutableParagraphStyle()
            style.lineHeightMultiple = 1.25
            style.paragraphSpacing = 6
            let dot = diagnostic.severity == .error ? "● " : "▲ "
            content.append(NSAttributedString(string: dot, attributes: [.font: Theme.mono(10.5), .foregroundColor: color, .paragraphStyle: style]))
            content.append(NSAttributedString(string: diagnostic.message, attributes: [.font: Theme.ui(12, .medium), .foregroundColor: Theme.text, .paragraphStyle: style]))
            if diagnostic.severity == .error {
                content.append(NSAttributedString(string: "   ", attributes: [.paragraphStyle: style]))
                let encoded = diagnostic.message.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                let url = URL(string: "apus-fix:\(diagnostic.line)?\(encoded)")!
                content.append(NSAttributedString(
                    string: L("Fix with Claude"),
                    attributes: [.font: Theme.ui(11.5, .semibold), .foregroundColor: Theme.dawn, .link: url, .paragraphStyle: style]))
            }
            if !markdown.isEmpty {
                content.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
            }
        }
        if !markdown.isEmpty {
            content.append(Markdown.render(markdown))
        }
        guard content.length > 0 else {
            hide()
            return
        }

        let maxWidth: CGFloat = 520
        let maxHeight: CGFloat = 280
        textView.textStorage?.setAttributedString(content)
        textView.frame = NSRect(x: 0, y: 0, width: maxWidth - 24, height: 10)
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let used = textView.layoutManager?.usedRect(for: textView.textContainer!) ?? NSSize(width: 240, height: 40).rect
        let width = min(maxWidth, max(180, ceil(used.width) + 28))
        textView.frame = NSRect(x: 0, y: 0, width: width - 4, height: 10)
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let finalUsed = textView.layoutManager?.usedRect(for: textView.textContainer!) ?? used
        let height = min(maxHeight, max(36, ceil(finalUsed.height) + 22))

        // カーソルの真上に出す。上に入らなければ下へ
        let visible = window.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = screenRect.minX - 6
        if x + width > visible.maxX - 12 { x = visible.maxX - width - 12 }
        if x < visible.minX + 12 { x = visible.minX + 12 }
        var y = screenRect.maxY + 6
        if y + height > visible.maxY - 12 { y = screenRect.minY - height - 6 }

        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    func hide() {
        anchorRange = nil
        guard let panel, panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func isHoveringSameRange(_ location: Int) -> Bool {
        guard isVisible, let anchorRange else { return false }
        return NSLocationInRange(location, anchorRange)
    }

    private func buildPanel() {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu

        let surface = SurfaceView(Theme.raised)
        surface.layer?.cornerRadius = 9
        surface.layer?.borderWidth = 1
        surface.layer?.borderColor = Theme.rule.cgColor
        surface.layer?.masksToBounds = true

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 12, height: 10)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.delegate = self
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]

        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.pin(to: surface)

        panel.contentView = surface
        self.panel = panel
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = link as? URL else { return false }
        if url.scheme == "apus-fix" {
            let rest = String(url.absoluteString.dropFirst("apus-fix:".count))
            let parts = rest.split(separator: "?", maxSplits: 1)
            let line = Int(parts.first ?? "0") ?? 0
            let message = parts.count > 1 ? (String(parts[1]).removingPercentEncoding ?? "") : ""
            hide()
            onFixDiagnostic?(message, line)
            return true
        }
        NSWorkspace.shared.open(url)
        return true
    }
}

private extension NSSize {
    var rect: NSRect { NSRect(origin: .zero, size: self) }
}
