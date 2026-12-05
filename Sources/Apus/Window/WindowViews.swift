import AppKit
import ApusCore

/// 区切り線を 1px の罫線として描く分割ビュー
final class ThinSplitView: NSSplitView {
    override var dividerThickness: CGFloat { 1 }
    override var dividerColor: NSColor { Theme.rule }
}

final class RootView: NSView {
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.deep.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
}
