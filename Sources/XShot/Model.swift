import AppKit

enum Tool: String, CaseIterable {
    case select, arrow, rect, ellipse, pen, text, highlight, pixelate, counter

    var title: String {
        switch self {
        case .select: "Auswählen / Verschieben"
        case .arrow: "Pfeil"
        case .rect: "Rechteck"
        case .ellipse: "Kreis / Oval"
        case .pen: "Stift"
        case .text: "Text"
        case .highlight: "Marker"
        case .pixelate: "Verpixeln"
        case .counter: "Nummer"
        }
    }

    /// Single-key shortcut in the editor.
    var key: String {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .rect: "r"
        case .ellipse: "o"
        case .pen: "p"
        case .text: "t"
        case .highlight: "h"
        case .pixelate: "b"
        case .counter: "n"
        }
    }

    var image: NSImage {
        let name = switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .rect: "rectangle"
        case .ellipse: "circle"
        case .pen: "scribble"
        case .text: "textformat"
        case .highlight: "highlighter"
        case .pixelate: "checkerboard.rectangle"
        case .counter: "1.circle"
        }
        return NSImage(systemSymbolName: name, accessibilityDescription: title)
            ?? NSImage(systemSymbolName: "questionmark", accessibilityDescription: title)!
    }
}

enum Palette {
    static let colors: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1), // red
        NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1), // yellow
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1), // green
        NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1), // blue
        NSColor(srgbRed: 0.10, green: 0.10, blue: 0.10, alpha: 1), // black
        NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1), // white
    ]
    static let names = ["Rot", "Gelb", "Grün", "Blau", "Schwarz", "Weiß"]
    /// Stroke widths in points: S, M, L.
    static let sizes: [CGFloat] = [3, 5, 8]
}

extension NSColor {
    var isLight: Bool {
        guard let c = usingColorSpace(.sRGB) else { return false }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.65
    }

    var contrasting: NSColor { isLight ? NSColor(white: 0.08, alpha: 1) : .white }
}

/// One annotation. Coordinates are image pixels, origin top-left.
struct Annotation {
    enum Shape {
        case arrow(CGPoint, CGPoint)
        case rect(CGRect)
        case ellipse(CGRect)
        case pen([CGPoint])
        case text(String, CGPoint)
        case highlight(CGRect)
        case pixelate(CGRect)
        case counter(Int, CGPoint)
    }

    var shape: Shape
    var color: NSColor
    /// Stroke width in points (multiplied by the image scale when drawn).
    var size: CGFloat

    var isMeaningful: Bool {
        switch shape {
        case let .arrow(a, b): hypot(b.x - a.x, b.y - a.y) > 4
        case let .rect(r), let .ellipse(r), let .highlight(r), let .pixelate(r): r.width > 3 && r.height > 3
        case let .pen(points): points.count > 1
        case let .text(s, _): !s.isEmpty
        case .counter: true
        }
    }

    func bounds(scale: CGFloat) -> CGRect {
        switch shape {
        case let .arrow(a, b):
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        case let .rect(r), let .ellipse(r), let .highlight(r), let .pixelate(r):
            return r.standardized
        case let .pen(points):
            guard let first = points.first else { return .zero }
            return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        case let .text(s, p):
            return Renderer.textBounds(s, at: p, size: size, scale: scale)
        case let .counter(_, c):
            let r = Renderer.counterRadius(size: size, scale: scale)
            return CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        }
    }

    func offsetBy(dx: CGFloat, dy: CGFloat) -> Annotation {
        func o(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        var copy = self
        switch shape {
        case let .arrow(a, b): copy.shape = .arrow(o(a), o(b))
        case let .rect(r): copy.shape = .rect(r.offsetBy(dx: dx, dy: dy))
        case let .ellipse(r): copy.shape = .ellipse(r.offsetBy(dx: dx, dy: dy))
        case let .highlight(r): copy.shape = .highlight(r.offsetBy(dx: dx, dy: dy))
        case let .pixelate(r): copy.shape = .pixelate(r.offsetBy(dx: dx, dy: dy))
        case let .pen(points): copy.shape = .pen(points.map(o))
        case let .text(s, p): copy.shape = .text(s, o(p))
        case let .counter(n, c): copy.shape = .counter(n, o(c))
        }
        return copy
    }
}

/// A captured (or opened) image plus its annotations.
final class ShotDocument {
    let image: CGImage
    let scale: CGFloat
    var baseName: String
    var context: ShotContext?
    var fileURL: URL?
    var annotations: [Annotation] = []
    var watermark: Bool

    init(image: CGImage, scale: CGFloat, baseName: String) {
        self.image = image
        self.scale = max(scale, 1)
        self.baseName = baseName
        self.watermark = Settings.watermarkEnabled && !Settings.watermarkText.isEmpty
    }

    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }
    var pointSize: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }

    var nextCounter: Int {
        annotations.reduce(0) { m, a in
            if case let .counter(n, _) = a.shape { return max(m, n) }
            return m
        } + 1
    }

    static func load(url: URL) -> ShotDocument? {
        guard let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data),
              let cg = rep.cgImage else { return nil }
        let scale = rep.size.width > 0 ? (CGFloat(rep.pixelsWide) / rep.size.width).rounded() : 1
        return ShotDocument(image: cg, scale: scale,
                            baseName: url.deletingPathExtension().lastPathComponent + "_annotiert")
    }
}
