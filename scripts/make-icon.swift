// アプリアイコンを CoreGraphics で描き、Resources/AppIcon.icns を作る。画像素材を持たないための仕組み
//   swift scripts/make-icon.swift
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// 1024 四方の座標で描く
func drawIcon(_ ctx: CGContext, size: CGFloat) {
    let s = size / 1024
    ctx.scaleBy(x: s, y: s)
    // macOS のアイコン格子：824 の角丸四角を中央に置く
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = CGPath(roundedRect: rect, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // 影
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(squircle)
    ctx.setFillColor(color(0x121A2B))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    // 空：上は深い紺、地平線に向かって藍、最下部だけ残照
    let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
        color(0x0B1220), color(0x172241), color(0x2B2A4A), color(0x5A4256),
    ] as CFArray, locations: [0, 0.55, 0.82, 1])!
    ctx.drawLinearGradient(sky, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // 地平線のにじみ
    let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
        color(0xF4C77D, 0.55), color(0xF4C77D, 0),
    ] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 600, y: 268), startRadius: 0, endCenter: CGPoint(x: 600, y: 268), endRadius: 420, options: [])
    // 地平線
    let horizonY: CGFloat = 268
    let line = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
        color(0x8DB4FF, 0.0), color(0x8DB4FF, 0.5), color(0xF4C77D, 1), color(0xF4C77D, 0),
    ] as CFArray, locations: [0, 0.35, 0.62, 1])!
    ctx.saveGState()
    ctx.clip(to: CGRect(x: 100, y: horizonY - 3, width: 824, height: 6))
    ctx.drawLinearGradient(line, start: CGPoint(x: 100, y: horizonY), end: CGPoint(x: 924, y: horizonY), options: [])
    ctx.restoreGState()
    // 地平線より下は少し暗く沈める
    ctx.setFillColor(color(0x0B1220, 0.30))
    ctx.fill(CGRect(x: 100, y: 100, width: 824, height: horizonY - 103))

    // アマツバメ：前へ張り出してから後ろへ反る鎌形の翼と、短い二股の尾。少し傾けて速さを出す
    let bird = CGMutablePath()
    var t = CGAffineTransform(translationX: 512, y: 572).rotated(by: -0.30).scaledBy(x: 0.84, y: 0.84)
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    bird.move(to: p(0, 92), transform: t)  // 頭
    bird.addCurve(to: p(34, 40), control1: p(22, 92), control2: p(32, 66), transform: t)  // 右肩
    // 右翼の前縁：外へ張り出し、先で後ろへ反って尖る
    bird.addCurve(to: p(360, -96), control1: p(130, 64), control2: p(270, 40), transform: t)
    // 右翼の後縁：先端から付け根へ、内側にえぐれた弧で戻る
    bird.addCurve(to: p(26, -18), control1: p(250, -40), control2: p(110, -20), transform: t)
    // 尾：二股
    bird.addLine(to: p(46, -150), transform: t)
    bird.addLine(to: p(0, -84), transform: t)
    bird.addLine(to: p(-46, -150), transform: t)
    bird.addLine(to: p(-26, -18), transform: t)
    // 左翼（右翼の鏡像）
    bird.addCurve(to: p(-360, -96), control1: p(-110, -20), control2: p(-250, -40), transform: t)
    bird.addCurve(to: p(-34, 40), control1: p(-270, 40), control2: p(-130, 64), transform: t)
    bird.addCurve(to: p(0, 92), control1: p(-32, 66), control2: p(-22, 92), transform: t)
    bird.closeSubpath()
    _ = t
    t = .identity
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 40, color: color(0xF4C77D, 0.45))
    ctx.addPath(bird)
    let birdGradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
        color(0xFFE2AE), color(0xF4C77D), color(0xE7A85A),
    ] as CFArray, locations: [0, 0.5, 1])!
    ctx.clip()
    ctx.drawLinearGradient(birdGradient, start: CGPoint(x: 512, y: 740), end: CGPoint(x: 512, y: 400), options: [])
    ctx.restoreGState()

    // 縁の光
    ctx.restoreGState()
    ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 185, cornerHeight: 185, transform: nil))
    ctx.setStrokeColor(color(0xFFFFFF, 0.10))
    ctx.setLineWidth(3)
    ctx.strokePath()
}

func png(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    drawIcon(context.cgContext, size: CGFloat(size))
    context.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try png(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try png(1024).write(to: root.appendingPathComponent("Resources/AppIcon.png"))
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "Resources/AppIcon.icns" : "iconutil failed")
