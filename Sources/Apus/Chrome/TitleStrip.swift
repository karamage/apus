import AppKit
import ApusCore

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
