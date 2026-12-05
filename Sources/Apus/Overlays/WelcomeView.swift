import AppKit
import ApusCore

/// フォルダを開く前の画面。左に名前と次の一歩、右にアマツバメの飛跡を一度だけ描く
final class WelcomeView: NSView {
    var onOpenFolder: (() -> Void)?
    var onNewPackage: (() -> Void)?
    var onOpenRecent: ((URL) -> Void)?
    var recents: [URL] = [] { didSet { rebuildRecents() } }
    var toolchain: [(String, Bool, String)] = [] { didSet { rebuildToolchain() } }
    private let recentStack = NSStackView()
    private let toolchainLabel = NSTextField(labelWithString: "")
    private let flight = CAShapeLayer()
    private let flightGlow = CAShapeLayer()
    private let flightHalo = CAShapeLayer()
    private let sky = CAGradientLayer()
    private var drewFlight = false
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.ink.cgColor
        // 背景のにじみは CAGradientLayer で描く。draw(_:) で描くと全面ぶんのビットマップを抱えることになる
        sky.colors = [Theme.hex(0x2A2A3A).cgColor, Theme.hex(0x1A2238).cgColor, Theme.ink.cgColor]
        sky.locations = [0, 0.25, 1]
        layer?.addSublayer(sky)

        for shape in [flightHalo, flightGlow, flight] {
            shape.fillColor = nil
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
        flight.strokeColor = Theme.dawn.withAlphaComponent(0.85).cgColor
        flight.lineWidth = 1.4
        // 光のにじみは影ではなく、太さの違う半透明の線を重ねて作る（影はオフスクリーン描画でメモリを食う）
        flightGlow.strokeColor = Theme.dawn.withAlphaComponent(0.16).cgColor
        flightGlow.lineWidth = 7
        flightHalo.strokeColor = Theme.dawn.withAlphaComponent(0.05).cgColor
        flightHalo.lineWidth = 22

        let name = label("Apus", font: Theme.serif(84, .regular), color: Theme.text)
        let kern = NSMutableAttributedString(string: "Apus", attributes: [.font: Theme.serif(84, .regular), .foregroundColor: Theme.text, .kern: -2.5])
        name.attributedStringValue = kern
        let tagline = label(L("Swift, without the weight."), font: Theme.serifItalic(24), color: Theme.muted)

        let open = FlatButton(L("Open Folder…"), symbol: "folder")
        open.keyHint = "⌘O"
        open.labelFont = Theme.ui(13.5, .medium)
        open.tint = Theme.text
        open.onClick = { [weak self] in self?.onOpenFolder?() }
        let new = FlatButton(L("New Swift Package…"), symbol: "shippingbox")
        new.keyHint = "⇧⌘N"
        new.labelFont = Theme.ui(13.5, .medium)
        new.tint = Theme.text
        new.onClick = { [weak self] in self?.onNewPackage?() }
        let actions = NSStackView(views: [open, new])
        actions.orientation = .vertical
        actions.alignment = .leading
        actions.spacing = 2

        let recentTitle = label(L("Recent"), font: Theme.ui(12, .semibold), color: Theme.faint)
        recentStack.orientation = .vertical
        recentStack.alignment = .leading
        recentStack.spacing = 0

        let column = NSStackView(views: [name, tagline, actions, recentTitle, recentStack])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 0
        column.setCustomSpacing(4, after: name)
        column.setCustomSpacing(44, after: tagline)
        column.setCustomSpacing(36, after: actions)
        column.setCustomSpacing(8, after: recentTitle)
        column.translatesAutoresizingMaskIntoConstraints = false
        // ボタンの面の左端ではなく、文字の頭を見出しと揃える
        actions.setHuggingPriority(.required, for: .horizontal)
        addSubview(column)

        toolchainLabel.translatesAutoresizingMaskIntoConstraints = false
        toolchainLabel.maximumNumberOfLines = 1
        addSubview(toolchainLabel)

        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 96),
            column.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -20),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            actions.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: -8),
            recentStack.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: -8),
            toolchainLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 96),
            toolchainLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -32),
            toolchainLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -32),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    private func rebuildRecents() {
        recentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if recents.isEmpty {
            let none = label(L("Folders you open appear here."), font: Theme.ui(12.5), color: Theme.faint)
            let wrapper = NSView()
            wrapper.translatesAutoresizingMaskIntoConstraints = false
            wrapper.addSubview(none)
            NSLayoutConstraint.activate([
                none.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 8),
                none.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 4),
                none.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -4),
                none.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            ])
            recentStack.addArrangedSubview(wrapper)
            return
        }
        for url in recents.prefix(6) {
            let button = RecentRow(url: url)
            button.onClick = { [weak self] in self?.onOpenRecent?(url) }
            recentStack.addArrangedSubview(button)
        }
    }

    private func rebuildToolchain() {
        let text = NSMutableAttributedString()
        for (index, entry) in toolchain.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: "      ", attributes: [.font: Theme.ui(11.5)])) }
            text.append(NSAttributedString(string: "● ", attributes: [.font: Theme.ui(8), .foregroundColor: entry.1 ? Theme.ok : Theme.faint, .baselineOffset: 1.5]))
            text.append(NSAttributedString(string: entry.0, attributes: [.font: Theme.ui(11.5, .medium), .foregroundColor: Theme.muted]))
            if !entry.2.isEmpty {
                text.append(NSAttributedString(string: " " + entry.2, attributes: [.font: Theme.ui(11.5), .foregroundColor: Theme.faint]))
            }
        }
        toolchainLabel.attributedStringValue = text
    }

    override func layout() {
        super.layout()
        // 右下の地平から昇り、二度旋回して左上へ抜ける一本の線
        let w = bounds.width
        let h = bounds.height
        let path = CGMutablePath()
        // 右下の外から低く入り、大きく弧を描いて一度だけ旋回し、上端の地平線へ抜ける
        path.move(to: CGPoint(x: w * 1.02, y: h * 0.80))
        path.addCurve(to: CGPoint(x: w * 0.70, y: h * 0.58), control1: CGPoint(x: w * 0.90, y: h * 0.80), control2: CGPoint(x: w * 0.76, y: h * 0.70))
        path.addCurve(to: CGPoint(x: w * 0.80, y: h * 0.40), control1: CGPoint(x: w * 0.64, y: h * 0.46), control2: CGPoint(x: w * 0.74, y: h * 0.36))
        path.addCurve(to: CGPoint(x: w * 0.77, y: h * 0.52), control1: CGPoint(x: w * 0.86, y: h * 0.44), control2: CGPoint(x: w * 0.84, y: h * 0.54))
        path.addCurve(to: CGPoint(x: w * 0.58, y: -h * 0.01), control1: CGPoint(x: w * 0.68, y: h * 0.50), control2: CGPoint(x: w * 0.60, y: h * 0.20))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for shape in [flight, flightGlow, flightHalo] {
            shape.frame = bounds
            shape.path = path
        }
        sky.frame = bounds
        CATransaction.commit()
        if !drewFlight, w > 0 {
            drewFlight = true
            drawFlight()
        }
    }

    private func drawFlight() {
        guard !Theme.reduceMotion else { return }
        for shape in [flight, flightGlow, flightHalo] {
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.toValue = 1
            draw.duration = 2.2
            draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0.05, 0.2, 1)
            shape.add(draw, forKey: "draw")
        }
    }

}

final class RecentRow: NSControl {
    let url: URL
    var onClick: (() -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }
    init(url: URL) {
        self.url = url
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        widthAnchor.constraint(equalToConstant: 460).isActive = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        setAccessibilityRole(.button)
        setAccessibilityLabel(L("Open {0}", url.lastPathComponent))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        if hovering {
            Theme.hover.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        let name = url.lastPathComponent as NSString
        let nameAttrs: [NSAttributedString.Key: Any] = [.font: Theme.ui(13.5), .foregroundColor: hovering ? Theme.dawn : Theme.text]
        name.draw(at: NSPoint(x: 8, y: 6), withAttributes: nameAttrs)
        let path = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath as NSString
        let x = 8 + name.size(withAttributes: nameAttrs).width + 12
        path.draw(with: NSRect(x: x, y: 8, width: bounds.width - x - 8, height: 16), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: Theme.ui(12), .foregroundColor: Theme.faint])
    }
}
