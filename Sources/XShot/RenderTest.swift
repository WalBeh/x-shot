import AppKit

/// `x-shot --render-test out.png` renders every annotation type onto a synthetic
/// Retina-sized image. Used to check the export pipeline without screen access.
enum RenderTest {
    static func run(output: String) -> Bool {
        let w = 1200, h = 760, scale: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.setFillColor(NSColor(white: 0.96, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.15).cgColor)
        ctx.fill(CGRect(x: 60, y: 60, width: 500, height: 300))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("Secret: hunter2 · 4111 1111 1111 1111" as NSString).draw(
            at: CGPoint(x: 640, y: 600),
            withAttributes: [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black])
        ("Top-left must stay top-left" as NSString).draw(
            at: CGPoint(x: 40, y: 700),
            withAttributes: [.font: NSFont.boldSystemFont(ofSize: 28), .foregroundColor: NSColor.darkGray])
        NSGraphicsContext.restoreGraphicsState()
        guard let base = ctx.makeImage() else { return false }

        let c = Palette.colors
        let annotations: [Annotation] = [
            Annotation(shape: .arrow(CGPoint(x: 700, y: 420), CGPoint(x: 420, y: 230), bend: nil), color: c[0], size: 5),
            Annotation(shape: .arrow(CGPoint(x: 860, y: 640), CGPoint(x: 1140, y: 640), bend: CGPoint(x: 1000, y: 540)),
                       color: c[3], size: 5),
            Annotation(shape: .rect(CGRect(x: 80, y: 380, width: 300, height: 160)), color: c[3], size: 5),
            Annotation(shape: .ellipse(CGRect(x: 820, y: 300, width: 300, height: 180)), color: c[2], size: 8),
            Annotation(shape: .pen([CGPoint(x: 100, y: 650), CGPoint(x: 160, y: 600), CGPoint(x: 240, y: 680), CGPoint(x: 320, y: 610)]),
                       color: c[0], size: 3),
            Annotation(shape: .text("Hier klicken", CGPoint(x: 720, y: 440)), color: c[0], size: 5),
            Annotation(shape: .text("Weißer Text", CGPoint(x: 120, y: 420)), color: c[5], size: 3),
            Annotation(shape: .highlight(CGRect(x: 30, y: 20, width: 440, height: 50)), color: c[1], size: 5),
            Annotation(shape: .pixelate(CGRect(x: 630, y: 120, width: 560, height: 60)), color: c[0], size: 5),
            Annotation(shape: .counter(1, CGPoint(x: 560, y: 560)), color: c[0], size: 5),
            Annotation(shape: .counter(2, CGPoint(x: 640, y: 560)), color: c[1], size: 5),
        ]
        guard let out = Renderer.export(image: base, scale: scale, annotations: annotations, watermark: "© x-shot test"),
              let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { return false }
        // Same picture as a "window" (transparent rounded corners) on the backdrop: <output>-window.png
        let rounded = CGContext(data: nil, width: out.width, height: out.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let full = CGRect(x: 0, y: 0, width: out.width, height: out.height)
        rounded.addPath(CGPath(roundedRect: full, cornerWidth: 24 * scale, cornerHeight: 24 * scale, transform: nil))
        rounded.clip()
        rounded.draw(out, in: full)
        guard let windowShot = rounded.makeImage(),
              let composed = Backdrop.compose(windowShot, scale: scale, watermark: "© x-shot test"),
              let png2 = NSBitmapImageRep(cgImage: composed).representation(using: .png, properties: [:]) else { return false }
        do {
            try png.write(to: URL(fileURLWithPath: output))
            try png2.write(to: URL(fileURLWithPath: (output as NSString).deletingPathExtension + "-window.png"))
            return true
        } catch {
            print("write failed: \(error)")
            return false
        }
    }
}
