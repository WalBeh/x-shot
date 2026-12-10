// Draws the x-shot app icon and writes Resources/AppIcon.icns.
// Run: ./tools/make-icon.sh   (compiles this file with swiftc, renders all sizes, calls iconutil)
import AppKit

/// Draw the icon into a square of `size` points (1024 = master).
func drawIcon(size: CGFloat) {
    let s = size / 1024
    let ctx = NSGraphicsContext.current!.cgContext

    // Body: macOS icon grid (824 × 824 centered, corner radius ~185) with a soft drop shadow.
    let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 28 * s,
                  color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 1).setFill()
    shape.fill()
    ctx.restoreGState()

    NSGradient(colors: [NSColor(calibratedRed: 0.22, green: 0.24, blue: 0.30, alpha: 1),
                        NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.12, alpha: 1)])!
        .draw(in: shape, angle: -90)

    // Viewfinder corners.
    let inset: CGFloat = 230 * s, arm: CGFloat = 150 * s
    let frame = body.insetBy(dx: inset - 100 * s, dy: inset - 100 * s)
    let corners = NSBezierPath()
    for (x, y, dx, dy) in [(frame.minX, frame.minY, 1.0, 1.0), (frame.maxX, frame.minY, -1.0, 1.0),
                           (frame.minX, frame.maxY, 1.0, -1.0), (frame.maxX, frame.maxY, -1.0, -1.0)] {
        corners.move(to: NSPoint(x: x, y: y + dy * arm))
        corners.line(to: NSPoint(x: x, y: y))
        corners.line(to: NSPoint(x: x + dx * arm, y: y))
    }
    corners.lineWidth = 46 * s
    corners.lineCapStyle = .round
    corners.lineJoinStyle = .round
    NSColor(white: 0.96, alpha: 1).setStroke()
    corners.stroke()

    // Red annotation arrow, bottom-left to top-right, with a subtle shadow like in the editor.
    let red = NSColor(calibratedRed: 1.0, green: 0.27, blue: 0.23, alpha: 1)
    let from = NSPoint(x: 360 * s, y: 360 * s), tip = NSPoint(x: 650 * s, y: 650 * s)
    let angle = atan2(tip.y - from.y, tip.x - from.x)
    let head: CGFloat = 150 * s, spread: CGFloat = .pi / 5.2
    let shaftEnd = NSPoint(x: tip.x - cos(angle) * head * 0.6, y: tip.y - sin(angle) * head * 0.6)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6 * s), blur: 16 * s,
                  color: NSColor.black.withAlphaComponent(0.45).cgColor)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    red.set()
    let shaft = NSBezierPath()
    shaft.move(to: from)
    shaft.line(to: shaftEnd)
    shaft.lineWidth = 58 * s
    shaft.lineCapStyle = .round
    shaft.stroke()
    let arrow = NSBezierPath()
    arrow.move(to: tip)
    arrow.line(to: NSPoint(x: tip.x - cos(angle - spread) * head, y: tip.y - sin(angle - spread) * head))
    arrow.line(to: NSPoint(x: tip.x - cos(angle + spread) * head, y: tip.y - sin(angle + spread) * head))
    arrow.close()
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 14 * s
    arrow.fill()
    arrow.stroke()
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

func png(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    drawIcon(size: CGFloat(pixels))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)  // .iconset folder
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try png(pixels: base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(pixels: base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
