import AppKit

enum Tool: String, CaseIterable {
    case select, arrow, rect, ellipse, pen, text, highlight, pixelate, counter

    var hasStroke: Bool { [.arrow, .rect, .ellipse, .pen].contains(self) }

    var title: String {
        switch self {
        case .select: L("Select / Move", "Auswählen / Verschieben")
        case .arrow: L("Arrow", "Pfeil")
        case .rect: L("Rectangle", "Rechteck")
        case .ellipse: L("Circle / Oval", "Kreis / Oval")
        case .pen: L("Pen", "Stift")
        case .text: "Text"
        case .highlight: L("Highlighter", "Marker")
        case .pixelate: L("Pixelate", "Verpixeln")
        case .counter: L("Number", "Nummer")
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
    static let names = [L("Red", "Rot"), L("Yellow", "Gelb"), L("Green", "Grün"), L("Blue", "Blau"), L("Black", "Schwarz"), L("White", "Weiß")]
    /// Preserve the stored S/M/L indices from earlier releases.
    static let sizes: [CGFloat] = [3, 5, 8, 1.5]
    static let displaySizes = sizes.sorted()
}

extension NSColor {
    var isLight: Bool {
        guard let c = usingColorSpace(.sRGB) else { return false }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.65
    }

    var contrasting: NSColor { isLight ? NSColor(white: 0.08, alpha: 1) : .white }
}

enum TextFace: CaseIterable {
    case standard, bold, mono

    var title: String {
        switch self {
        case .standard: L("Regular", "Standard")
        case .bold: L("Bold", "Fett")
        case .mono: "Mono"
        }
    }

    func font(at size: CGFloat) -> NSFont {
        switch self {
        case .standard: .systemFont(ofSize: size)
        case .bold: .boldSystemFont(ofSize: size)
        case .mono: .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }
}

struct AnnotationStyle: Equatable {
    var color: NSColor
    var size: CGFloat
    var dashed = false
    var face: TextFace = .bold
}

/// One annotation. Coordinates are image pixels, origin top-left.
struct Annotation: Equatable {
    enum Shape: Equatable {
        /// Start, tip and an optional point the arrow curves through (nil = straight).
        case arrow(CGPoint, CGPoint, bend: CGPoint?)
        case rect(CGRect)
        case ellipse(CGRect)
        case pen([CGPoint])
        case text(String, CGPoint)
        case highlight(CGRect)
        case pixelate(CGRect)
        case counter(Int, CGPoint)
    }

    var shape: Shape
    var style: AnnotationStyle

    var tool: Tool {
        switch shape {
        case .arrow: .arrow
        case .rect: .rect
        case .ellipse: .ellipse
        case .pen: .pen
        case .text: .text
        case .highlight: .highlight
        case .pixelate: .pixelate
        case .counter: .counter
        }
    }

    var isMeaningful: Bool {
        switch shape {
        case let .arrow(a, b, _): hypot(b.x - a.x, b.y - a.y) > 4
        case let .rect(r), let .ellipse(r), let .highlight(r), let .pixelate(r): r.width > 3 && r.height > 3
        case let .pen(points): points.count > 1
        case let .text(s, _): !s.isEmpty
        case .counter: true
        }
    }

    func bounds(scale: CGFloat) -> CGRect {
        switch shape {
        case let .arrow(a, b, bend):
            let points = ArrowGeometry.points(a, b, bend: bend)
            return points.dropFirst().reduce(CGRect(origin: a, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        case let .rect(r), let .ellipse(r), let .highlight(r), let .pixelate(r):
            return r.standardized
        case let .pen(points):
            guard let first = points.first else { return .zero }
            return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        case let .text(s, p):
            return Renderer.textBounds(s, at: p, style: style, scale: scale)
        case let .counter(_, c):
            let r = Renderer.counterRadius(size: style.size, scale: scale)
            return CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        }
    }

    func offsetBy(dx: CGFloat, dy: CGFloat) -> Annotation {
        func o(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        var copy = self
        switch shape {
        case let .arrow(a, b, bend): copy.shape = .arrow(o(a), o(b), bend: bend.map(o))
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

extension Annotation {
    init(shape: Shape, color: NSColor, size: CGFloat) {
        self.init(shape: shape, style: AnnotationStyle(color: color, size: size))
    }
}

/// A curved arrow is a quadratic Bézier that passes through its `bend` point halfway (t = 0.5),
/// so the handle the user drags always sits on the line.
enum ArrowGeometry {
    static func control(_ s: CGPoint, _ e: CGPoint, bend: CGPoint?) -> CGPoint? {
        guard let m = bend else { return nil }
        return CGPoint(x: 2 * m.x - (s.x + e.x) / 2, y: 2 * m.y - (s.y + e.y) / 2)
    }

    /// Where the bend handle sits: the bend point, or the middle of a straight arrow.
    static func middle(_ s: CGPoint, _ e: CGPoint, bend: CGPoint?) -> CGPoint {
        bend ?? CGPoint(x: (s.x + e.x) / 2, y: (s.y + e.y) / 2)
    }

    /// The arrow as a polyline (for hit testing, bounds and length).
    static func points(_ s: CGPoint, _ e: CGPoint, bend: CGPoint?, count: Int = 32) -> [CGPoint] {
        guard let c = control(s, e, bend: bend) else { return [s, e] }
        return (0...count).map { i in
            let t = CGFloat(i) / CGFloat(count), u = 1 - t
            return CGPoint(x: u * u * s.x + 2 * u * t * c.x + t * t * e.x,
                           y: u * u * s.y + 2 * u * t * c.y + t * t * e.y)
        }
    }

    static func length(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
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
    /// A single window (Space + click). Only those can get the backdrop.
    let isWindow: Bool
    /// Window placed on a gradient with margin and shadow, for sharing.
    var background: Bool

    init(image: CGImage, scale: CGFloat, baseName: String, isWindow: Bool = false) {
        self.image = image
        self.scale = max(scale, 1)
        self.baseName = baseName
        self.watermark = Settings.watermarkEnabled && !Settings.watermarkText.isEmpty
        self.isWindow = isWindow
        self.background = isWindow && Settings.windowBackground
    }

    /// When it was captured (the file name starts with it).
    let date = Date()

    /// The context as it may be used for file name and metadata: once anything is pixelated, recognized text
    /// and everything derived from it is dropped, so a redacted secret can't survive in the name or the xattrs.
    var effectiveContext: ShotContext? {
        guard var c = context else { return nil }
        if annotations.contains(where: { if case .pixelate = $0.shape { true } else { false } }) {
            c.ocrLines = []
            c.headline = nil
            c.aiTopic = nil
        }
        return c
    }

    /// Name from the context; documents opened from a file (no context) keep their name.
    func refreshName() {
        guard context != nil else { return }
        baseName = Naming.baseName(date: date, context: effectiveContext)
    }

    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }
    /// Margin around the window when the backdrop is on, in image pixels.
    var backdropPadding: CGFloat { background ? Backdrop.padding(for: pixelSize, scale: scale) : 0 }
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
                            baseName: url.deletingPathExtension().lastPathComponent + L("_annotated", "_annotiert"))
    }
}
