// Draws the app icon into an .iconset folder.
// Usage: swift scripts/make_icon.swift build/AppIcon.iconset
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Drawn in a 1024×1024 point space (Apple's icon grid: 824pt rounded square).
func draw() {
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -14)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.set()
    color(0x0F2A24).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0x2F7A63), ending: color(0x0E2620))!.draw(in: shape, angle: -90)

    // Three cattails.
    let stems: [(x: CGFloat, headTop: CGFloat)] = [(392, 700), (512, 790), (632, 650)]
    for stem in stems {
        let headHeight: CGFloat = 200, headWidth: CGFloat = 58
        let headBottom = stem.headTop - headHeight

        let stalk = NSBezierPath()
        stalk.move(to: NSPoint(x: stem.x, y: 345))
        stalk.line(to: NSPoint(x: stem.x, y: stem.headTop + 60))
        stalk.lineWidth = 12
        stalk.lineCapStyle = .round
        color(0xCDE8C4).setStroke()
        stalk.stroke()

        let head = NSBezierPath(
            roundedRect: NSRect(x: stem.x - headWidth / 2, y: headBottom, width: headWidth, height: headHeight),
            xRadius: headWidth / 2, yRadius: headWidth / 2)
        NSGradient(starting: color(0xA8713A), ending: color(0x6B3F1C))!.draw(in: head, angle: 0)
    }

    // Leaves sweeping out from the base.
    for (dx, height) in [(-1.0, 300.0), (1.0, 260.0)] as [(CGFloat, CGFloat)] {
        let leaf = NSBezierPath()
        leaf.move(to: NSPoint(x: 512, y: 345))
        leaf.curve(to: NSPoint(x: 512 + dx * 230, y: 345 + height),
                   controlPoint1: NSPoint(x: 512 + dx * 40, y: 345 + height * 0.5),
                   controlPoint2: NSPoint(x: 512 + dx * 150, y: 345 + height * 0.8))
        leaf.curve(to: NSPoint(x: 512 + dx * 24, y: 345),
                   controlPoint1: NSPoint(x: 512 + dx * 120, y: 345 + height * 0.6),
                   controlPoint2: NSPoint(x: 512 + dx * 60, y: 345 + height * 0.2))
        color(0x7FC29B, 0.85).setFill()
        leaf.fill()
    }

    // "HAP" label.
    let base = NSFont.systemFont(ofSize: 150, weight: .heavy)
    let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 150) } ?? base
    let text = NSAttributedString(string: "HAP", attributes: [
        .font: font, .foregroundColor: NSColor.white.withAlphaComponent(0.95), .kern: 6,
    ])
    let size = text.size()
    text.draw(at: NSPoint(x: 512 - size.width / 2, y: 150))
}

func png(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    try png(pixels: points).write(to: outDir.appendingPathComponent("icon_\(points)x\(points).png"))
    try png(pixels: points * 2).write(to: outDir.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
