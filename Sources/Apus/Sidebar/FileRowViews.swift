import AppKit
import ApusCore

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
