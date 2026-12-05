import AppKit
import ApusCore

/// 差分の本文。見えている行だけを描くので、長いファイルでも重くならない
final class DiffTextView: NSView {
    static let rowHeight: CGFloat = 19
    var lines: [DiffLine] = []
    override var isFlipped: Bool { true }

    var contentWidth: CGFloat {
        let longest = lines.max { $0.text.count < $1.text.count }?.text ?? ""
        return (longest as NSString).size(withAttributes: [.font: Theme.mono(12)]).width + 140
    }

    /// 行を差し替え、スクロールの中で大きさを合わせて、最初の変更行まで送る
    func display(_ lines: [DiffLine], in scroll: NSScrollView) {
        self.lines = lines
        frame = NSRect(
            x: 0, y: 0, width: max(scroll.contentSize.width, contentWidth),
            height: max(scroll.contentSize.height, CGFloat(lines.count) * Self.rowHeight + 24))
        needsDisplay = true
        let first = lines.firstIndex { $0.kind == .added || $0.kind == .removed } ?? 0
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, CGFloat(first) * Self.rowHeight - 80)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if let scroll = enclosingScrollView {
            let targetWidth = max(scroll.contentSize.width, contentWidth)
            if abs(frame.width - targetWidth) > 0.5 {
                frame.size.width = targetWidth
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.ink.setFill()
        dirtyRect.fill()
        let first = max(0, Int((dirtyRect.minY - 12) / Self.rowHeight))
        let last = min(lines.count, Int((dirtyRect.maxY - 12) / Self.rowHeight) + 1)
        guard first < last else { return }
        let numberAttrs: [NSAttributedString.Key: Any] = [.font: Theme.mono(10.5), .foregroundColor: Theme.faint]
        let lexer = SwiftLexer()
        for index in first..<last {
            let line = lines[index]
            let y = 12 + CGFloat(index) * Self.rowHeight
            let row = NSRect(x: 0, y: y, width: bounds.width, height: Self.rowHeight)
            switch line.kind {
            case .added:
                Theme.ok.withAlphaComponent(0.09).setFill()
                row.fill()
                Theme.ok.withAlphaComponent(0.7).setFill()
                NSRect(x: 0, y: y, width: 2, height: Self.rowHeight).fill()
            case .removed:
                Theme.error.withAlphaComponent(0.08).setFill()
                row.fill()
                Theme.error.withAlphaComponent(0.6).setFill()
                NSRect(x: 0, y: y, width: 2, height: Self.rowHeight).fill()
            case .fold:
                // 畳んだ変わらない行。罫線の間に行数だけを出す
                Theme.hover.setFill()
                row.fill()
                let label = L("{0} unchanged lines", line.hidden) as NSString
                label.draw(at: NSPoint(x: 114, y: y + 3), withAttributes: [.font: Theme.ui(11), .foregroundColor: Theme.faint])
                ("⋯" as NSString).draw(at: NSPoint(x: 62, y: y + 1), withAttributes: [.font: Theme.mono(12), .foregroundColor: Theme.faint])
                continue
            case .same: break
            }
            let old = line.oldNumber.map(String.init) ?? ""
            let new = line.newNumber.map(String.init) ?? ""
            (old as NSString).draw(at: NSPoint(x: 44 - (old as NSString).size(withAttributes: numberAttrs).width, y: y + 3), withAttributes: numberAttrs)
            (new as NSString).draw(at: NSPoint(x: 86 - (new as NSString).size(withAttributes: numberAttrs).width, y: y + 3), withAttributes: numberAttrs)
            let sign = line.kind == .added ? "+" : line.kind == .removed ? "−" : " "
            (sign as NSString).draw(at: NSPoint(x: 98, y: y + 2), withAttributes: [.font: Theme.mono(12), .foregroundColor: line.kind == .added ? Theme.ok : Theme.error])
            let text = NSMutableAttributedString(string: line.text, attributes: [.font: Theme.mono(12), .foregroundColor: Theme.text])
            for token in lexer.tokenize(line.text) where token.kind != .plain {
                text.addAttribute(.foregroundColor, value: Theme.color(for: token.kind), range: NSRange(location: token.location, length: token.length))
            }
            if line.kind == .same { text.addAttribute(.foregroundColor, value: Theme.muted, range: NSRange(location: 0, length: text.length)) }
            text.draw(at: NSPoint(x: 114, y: y + 2))
        }
    }
}
