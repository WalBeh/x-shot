import AppKit
import ScreenCaptureKit

struct CapturedShot {
    let image: CGImage
    /// Pixels per point of the captured image (2 on Retina).
    let scale: CGFloat
    /// Selected region in global CoreGraphics coordinates (top-left origin, points).
    let globalRect: CGRect
    /// Topmost window under the selection (from the moment the screen was frozen).
    var window: WindowInfo?
}

/// Freezes every display, shows a selection overlay on each, returns the cropped region.
@MainActor
final class CaptureController {
    private(set) var isActive = false
    private var overlays: [SelectionWindow] = []
    private var windows: [WindowInfo] = []
    private var completion: ((CapturedShot?) -> Void)?

    func start(completion: @escaping (CapturedShot?) -> Void) {
        guard !isActive else { return }
        isActive = true
        self.completion = completion
        Task {
            do {
                let frozen = try await Self.snapshotScreens()
                guard !frozen.isEmpty else { throw CaptureError.noDisplay }
                windows = WindowList.snapshot() // before our overlays cover everything
                showOverlays(frozen)
            } catch {
                finish(nil)
                if !CGPreflightScreenCaptureAccess() {
                    Permissions.requestScreenRecording()
                } else {
                    Alerts.show("Aufnahme fehlgeschlagen", error.localizedDescription)
                }
            }
        }
    }

    private static func snapshotScreens() async throws -> [(NSScreen, CGImage)] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var result: [(NSScreen, CGImage)] = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID,
                  let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let config = SCStreamConfiguration()
            let scale = screen.backingScaleFactor
            config.width = Int((screen.frame.width * scale).rounded())
            config.height = Int((screen.frame.height * scale).rounded())
            config.showsCursor = false
            config.captureResolution = .best
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            result.append((screen, image))
        }
        return result
    }

    private func showOverlays(_ frozen: [(NSScreen, CGImage)]) {
        for (screen, image) in frozen {
            overlays.append(SelectionWindow(screen: screen, image: image) { [weak self] shot in
                self?.finish(shot)
            })
        }
        NSApp.activate(ignoringOtherApps: true)
        overlays.forEach { $0.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        (overlays.first { $0.frame.contains(mouse) } ?? overlays.first)?.makeKey()
    }

    private func finish(_ shot: CapturedShot?) {
        overlays.forEach { $0.orderOut(nil) }
        overlays.removeAll()
        isActive = false
        var shot = shot
        if let rect = shot?.globalRect { shot?.window = WindowList.window(under: rect, in: windows) }
        windows = []
        let done = completion
        completion = nil
        done?(shot)
    }
}

enum CaptureError: LocalizedError {
    case noDisplay
    var errorDescription: String? { "Kein Bildschirm gefunden." }
}

@MainActor
enum Permissions {
    static func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
        let alert = NSAlert()
        alert.messageText = "Bildschirmaufnahme erlauben"
        alert.informativeText = "x-shot braucht die Berechtigung „Bildschirm- & Systemaudioaufnahme“. "
            + "Aktiviere x-shot in den Systemeinstellungen und starte x-shot danach neu."
        alert.addButton(withTitle: "Systemeinstellungen öffnen")
        alert.addButton(withTitle: "Abbrechen")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}

// MARK: - Overlay

final class SelectionWindow: NSWindow {
    init(screen: NSScreen, image: CGImage, onFinish: @escaping (CapturedShot?) -> Void) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size), image: image,
                                 screenFrame: screen.frame, onFinish: onFinish)
        contentView = view
        makeFirstResponder(view)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class SelectionView: NSView {
    private let image: CGImage
    private let nsImage: NSImage
    private let screenFrame: CGRect
    private let onFinish: (CapturedShot?) -> Void
    private var start: NSPoint?
    private var current: NSPoint?
    private var mouse: NSPoint?
    private var finished = false

    init(frame: NSRect, image: CGImage, screenFrame: CGRect, onFinish: @escaping (CapturedShot?) -> Void) {
        self.image = image
        self.screenFrame = screenFrame
        self.nsImage = NSImage(cgImage: image, size: frame.size)
        self.onFinish = onFinish
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Image pixels per view point.
    private var pixelScale: CGFloat { CGFloat(image.width) / max(bounds.width, 1) }

    private var selection: NSRect? {
        guard let s = start, let c = current else { return nil }
        return NSRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self))
        super.updateTrackingAreas()
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        nsImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)

        let dim = NSBezierPath(rect: bounds)
        if let sel = selection {
            dim.append(NSBezierPath(rect: sel))
            dim.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(0.35).setFill()
        dim.fill()

        if let sel = selection {
            NSColor.white.setStroke()
            let border = NSBezierPath(rect: sel.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = 1
            border.stroke()
            let w = Int((sel.width * pixelScale).rounded()), h = Int((sel.height * pixelScale).rounded())
            drawLabel("\(w) × \(h)", below: sel)
        } else if let m = mouse {
            NSColor.white.withAlphaComponent(0.55).setStroke()
            let cross = NSBezierPath()
            cross.move(to: NSPoint(x: m.x, y: bounds.minY)); cross.line(to: NSPoint(x: m.x, y: bounds.maxY))
            cross.move(to: NSPoint(x: bounds.minX, y: m.y)); cross.line(to: NSPoint(x: bounds.maxX, y: m.y))
            cross.lineWidth = 1
            cross.stroke()
        }
        if let m = mouse { drawLoupe(at: m) }
    }

    private func drawLabel(_ text: String, below rect: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var box = NSRect(x: rect.minX, y: rect.maxY + 6, width: size.width + 12, height: size.height + 6)
        if box.maxY > bounds.maxY { box.origin.y = rect.minY - box.height - 6 }
        if box.minY < bounds.minY { box.origin.y = rect.minY + 6 }
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(at: NSPoint(x: box.minX + 6, y: box.minY + 3), withAttributes: attrs)
    }

    /// Magnified view of the pixels around the cursor for precise selection.
    private func drawLoupe(at p: NSPoint) {
        let pixels: CGFloat = 15, side: CGFloat = 120
        let s = pixelScale
        let src = CGRect(x: (p.x * s - pixels / 2).rounded(), y: (p.y * s - pixels / 2).rounded(), width: pixels, height: pixels)
        guard let crop = image.cropping(to: src), crop.width == Int(pixels), crop.height == Int(pixels) else { return }

        var box = NSRect(x: p.x + 20, y: p.y + 20, width: side, height: side)
        if box.maxX > bounds.maxX { box.origin.x = p.x - 20 - side }
        if box.maxY > bounds.maxY { box.origin.y = p.y - 20 - side }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .none
        let clip = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
        clip.addClip()
        NSImage(cgImage: crop, size: box.size).draw(in: box, from: .zero, operation: .copy, fraction: 1,
                                                     respectFlipped: true, hints: nil)
        let cell = side / pixels
        let center = NSRect(x: box.midX - cell / 2, y: box.midY - cell / 2, width: cell, height: cell)
        NSColor.systemRed.setStroke()
        NSBezierPath(rect: center).stroke()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.setStroke()
        let ring = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
        ring.lineWidth = 2
        ring.stroke()
    }

    // MARK: Events

    private func point(_ event: NSEvent) -> NSPoint {
        let p = convert(event.locationInWindow, from: nil)
        return NSPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }

    override func mouseMoved(with event: NSEvent) {
        mouse = point(event)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        start = point(event)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = point(event)
        mouse = current
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let sel = selection else { return }
        // A plain click (no drag) captures the whole screen.
        finish(sel.width < 4 && sel.height < 4 ? bounds : sel)
    }

    override func rightMouseDown(with event: NSEvent) { finish(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish(nil) } else { super.keyDown(with: event) }
    }

    private func finish(_ rect: NSRect?) {
        guard !finished else { return }
        finished = true
        guard let rect else { onFinish(nil); return }
        let s = pixelScale
        let px = CGRect(x: rect.minX * s, y: rect.minY * s, width: rect.width * s, height: rect.height * s).integral
        guard let cropped = image.cropping(to: px) else { onFinish(nil); return }
        // View is flipped within this screen; CG global space has its origin at the primary screen's top-left.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screenFrame.height
        let global = CGRect(x: screenFrame.minX + rect.minX,
                            y: primaryHeight - screenFrame.maxY + rect.minY,
                            width: rect.width, height: rect.height)
        onFinish(CapturedShot(image: cropped, scale: s, globalRect: global))
    }
}
