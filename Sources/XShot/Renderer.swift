import AppKit

/// Draws annotations. All drawing happens in image-pixel coordinates with a
/// flipped (top-left origin) NSGraphicsContext — the same code serves the
/// on-screen canvas and the exported PNG.
enum Renderer {
    static func fontSize(for size: CGFloat) -> CGFloat { 10 + size * 2.5 }
    static func counterRadius(size: CGFloat, scale: CGFloat) -> CGFloat { (8 + size * 1.6) * scale }

    static func textAttributes(_ style: AnnotationStyle, scale: CGFloat, outline: Bool) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [
            .font: style.face.font(at: fontSize(for: style.size) * scale),
            .foregroundColor: style.color,
        ]
        if outline {
            attrs[.strokeColor] = style.color.contrasting
            attrs[.strokeWidth] = 22.0 // positive = outline only, % of font size
        }
        return attrs
    }

    static func textBounds(_ s: String, at p: CGPoint, style: AnnotationStyle, scale: CGFloat) -> CGRect {
        let attrs = textAttributes(style, scale: scale, outline: false)
        return CGRect(origin: p, size: (s as NSString).size(withAttributes: attrs))
    }

    // MARK: Export

    static func export(_ doc: ShotDocument) -> CGImage? {
        let mark = doc.watermark ? Settings.watermarkText : ""
        let watermark = mark.isEmpty ? nil : mark
        guard doc.background else {
            return export(image: doc.image, scale: doc.scale, annotations: doc.annotations, watermark: watermark)
        }
        // Annotate the window first, then place it on the backdrop; the watermark goes on the backdrop.
        guard let window = export(image: doc.image, scale: doc.scale, annotations: doc.annotations, watermark: nil) else { return nil }
        return Backdrop.compose(window, scale: doc.scale, watermark: watermark)
    }

    static func export(image: CGImage, scale: CGFloat, annotations: [Annotation], watermark: String?) -> CGImage? {
        let w = image.width, h = image.height
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        for a in annotations { draw(a, base: image, scale: scale) }
        if let watermark { drawWatermark(watermark, imageSize: CGSize(width: w, height: h), scale: scale) }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    // MARK: Annotations

    static func draw(_ a: Annotation, base: CGImage, scale: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = a.style.size * scale
        func stroke(_ path: NSBezierPath) {
            path.lineWidth = w
            if a.style.dashed {
                path.setLineDash([max(5 * scale, 3 * w), max(4 * scale, 2 * w)], count: 2, phase: 0)
            }
            path.stroke()
        }
        ctx.saveGState()
        defer { ctx.restoreGState() }

        func withShadow(_ body: () -> Void) {
            ctx.setShadow(offset: CGSize(width: 0, height: -1.5 * scale), blur: 4 * scale,
                          color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            body()
            ctx.endTransparencyLayer()
        }

        a.style.color.setStroke()
        a.style.color.setFill()

        switch a.shape {
        case let .arrow(s, e, bend):
            withShadow { drawArrow(from: s, to: e, bend: bend, width: w, stroke: stroke) }

        case let .rect(r):
            withShadow {
                let p = NSBezierPath(roundedRect: r.standardized, xRadius: w * 0.8, yRadius: w * 0.8)
                stroke(p)
            }

        case let .ellipse(r):
            withShadow {
                let p = NSBezierPath(ovalIn: r.standardized)
                stroke(p)
            }

        case let .pen(points):
            guard let first = points.first else { return }
            withShadow {
                let p = NSBezierPath()
                p.move(to: first)
                for pt in points.dropFirst() { p.line(to: pt) }
                p.lineCapStyle = .round
                p.lineJoinStyle = .round
                stroke(p)
            }

        case let .highlight(r):
            ctx.setBlendMode(.multiply)
            a.style.color.withAlphaComponent(0.45).setFill()
            NSBezierPath(rect: r.standardized).fill()

        case let .pixelate(r):
            pixelate(r, base: base, scale: scale, in: ctx)

        case let .counter(n, c):
            let radius = counterRadius(size: a.style.size, scale: scale)
            withShadow {
                NSBezierPath(ovalIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)).fill()
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: radius * 1.15, weight: .bold),
                .foregroundColor: a.style.color.contrasting,
            ]
            let label = "\(n)" as NSString
            let size = label.size(withAttributes: attrs)
            label.draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2), withAttributes: attrs)

        case let .text(s, p):
            NSAttributedString(string: s, attributes: textAttributes(a.style, scale: scale, outline: true)).draw(at: p)
            NSAttributedString(string: s, attributes: textAttributes(a.style, scale: scale, outline: false)).draw(at: p)
        }
    }

    private static func drawArrow(from s: CGPoint, to e: CGPoint, bend: CGPoint?, width w: CGFloat,
                                  stroke: (NSBezierPath) -> Void) {
        let control = ArrowGeometry.control(s, e, bend: bend)
        let length = ArrowGeometry.length(ArrowGeometry.points(s, e, bend: bend))
        guard length > 1 else { return }
        // The head points along the line's direction at the tip (for a curve: from the control point).
        var from = s
        if let c = control, hypot(e.x - c.x, e.y - c.y) > 1 { from = c }
        let angle = atan2(e.y - from.y, e.x - from.x)
        let head = min(max(w * 4, 10), length * 0.8)
        let spread = CGFloat.pi / 7
        let p1 = CGPoint(x: e.x - head * cos(angle - spread), y: e.y - head * sin(angle - spread))
        let p2 = CGPoint(x: e.x - head * cos(angle + spread), y: e.y - head * sin(angle + spread))
        let back = head * cos(spread) * 0.8
        let shaftEnd = CGPoint(x: e.x - back * cos(angle), y: e.y - back * sin(angle))

        let shaft = NSBezierPath()
        shaft.move(to: s)
        if let c = control {
            // The quadratic curve, written as the equivalent cubic.
            shaft.curve(to: shaftEnd,
                        controlPoint1: CGPoint(x: s.x + 2 / 3 * (c.x - s.x), y: s.y + 2 / 3 * (c.y - s.y)),
                        controlPoint2: CGPoint(x: shaftEnd.x + 2 / 3 * (c.x - shaftEnd.x), y: shaftEnd.y + 2 / 3 * (c.y - shaftEnd.y)))
        } else {
            shaft.line(to: shaftEnd)
        }
        shaft.lineCapStyle = .round
        stroke(shaft)

        let tip = NSBezierPath()
        tip.move(to: e)
        tip.line(to: p1)
        tip.line(to: p2)
        tip.close()
        tip.lineJoinStyle = .round
        tip.lineWidth = max(1, w * 0.4)
        tip.fill()
        tip.stroke()
    }

    /// Real pixelation (downsample + nearest-neighbour upscale) — not reversible like a light blur.
    private static func pixelate(_ r: CGRect, base: CGImage, scale: CGFloat, in ctx: CGContext) {
        let rect = r.standardized.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height)).integral
        guard rect.width >= 2, rect.height >= 2, let crop = base.cropping(to: rect) else { return }
        let block = max(6, 8 * scale)
        let tw = max(1, Int((rect.width / block).rounded(.up)))
        let th = max(1, Int((rect.height / block).rounded(.up)))
        guard let small = CGContext(data: nil, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        small.interpolationQuality = .high
        small.draw(crop, in: CGRect(x: 0, y: 0, width: tw, height: th))
        guard let tiny = small.makeImage() else { return }
        ctx.interpolationQuality = .none
        drawUpright(tiny, in: rect, ctx: ctx)
    }

    /// Draws a CGImage the right way up into a flipped context.
    static func drawUpright(_ image: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    // MARK: Watermark

    static func drawWatermark(_ text: String, imageSize: CGSize, scale: CGFloat) {
        let fontSize = max(11 * scale, min(imageSize.width, imageSize.height) * 0.028)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = fontSize * 0.25
        shadow.shadowOffset = .zero
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.8),
            .shadow: shadow,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let margin = max(8 * scale, fontSize * 0.6)
        let p = CGPoint(x: imageSize.width - size.width - margin, y: imageSize.height - size.height - margin)
        (text as NSString).draw(at: p, withAttributes: attrs)
    }
}

/// Gradient backdrop with margin and a soft shadow behind a window capture, for sharing.
enum Backdrop {
    static let colors = [NSColor(srgbRed: 0.40, green: 0.53, blue: 0.96, alpha: 1),
                         NSColor(srgbRed: 0.66, green: 0.47, blue: 0.93, alpha: 1)]

    /// Margin in image pixels: generous, but not more than the window needs.
    static func padding(for size: CGSize, scale: CGFloat) -> CGFloat {
        max(40 * scale, min(size.width, size.height) * 0.08).rounded()
    }

    static func drawGradient(in rect: CGRect) {
        NSGradient(colors: colors)?.draw(in: rect, angle: -35)
    }

    /// Shadow for the window drawn next; it follows the window's alpha, so rounded corners stay rounded.
    static func setWindowShadow(_ ctx: CGContext, scale: CGFloat) {
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 30 * scale, // base space: negative = down
                      color: NSColor.black.withAlphaComponent(0.4).cgColor)
    }

    static func compose(_ window: CGImage, scale: CGFloat, watermark: String?) -> CGImage? {
        let pad = padding(for: CGSize(width: window.width, height: window.height), scale: scale)
        let w = window.width + Int(2 * pad), h = window.height + Int(2 * pad)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let outer = CGRect(x: 0, y: 0, width: w, height: h)
        let inner = CGRect(x: pad, y: pad, width: CGFloat(window.width), height: CGFloat(window.height))
        drawGradient(in: outer)
        ctx.saveGState()
        setWindowShadow(ctx, scale: scale)
        Renderer.drawUpright(window, in: inner, ctx: ctx)
        ctx.restoreGState()
        if let watermark { Renderer.drawWatermark(watermark, imageSize: outer.size, scale: scale) }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}
