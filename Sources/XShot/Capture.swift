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
    /// Captured with Space + click: a single window (gets the optional backdrop in the editor).
    var isWindow = false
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
                    Alerts.show(L("Capture failed", "Aufnahme fehlgeschlagen"), error.localizedDescription)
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
        windowMode = false
        for (screen, image) in frozen {
            let overlay = SelectionWindow(screen: screen, image: image, windows: windows)
            overlay.selectionView.onFinish = { [weak self] shot in self?.finish(shot) }
            overlay.selectionView.onWindow = { [weak self] window, fallback in self?.captureWindow(window, fallback: fallback) }
            overlay.selectionView.onToggleWindowMode = { [weak self] in self?.toggleWindowMode() }
            overlays.append(overlay)
        }
        NSApp.activate(ignoringOtherApps: true)
        overlays.forEach { $0.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        (overlays.first { $0.frame.contains(mouse) } ?? overlays.first)?.makeKey()
    }

    /// Space toggles between area selection and picking a single window (like ⌘⇧4, Space).
    private var windowMode = false

    private func toggleWindowMode() {
        windowMode.toggle()
        overlays.forEach { $0.selectionView.windowMode = windowMode }
    }

    /// A single window, captured on its own: nothing overlapping, rounded corners transparent, no shadow
    /// (a shadow would make ScreenCaptureKit shrink the window into the frame, slightly blurring it).
    private func captureWindow(_ window: WindowInfo, fallback: CapturedShot?) {
        overlays.forEach { $0.orderOut(nil) }
        Task {
            // Give the window its active look back (our overlay took the focus), then capture it.
            NSRunningApplication(processIdentifier: window.pid)?.activate()
            try? await Task.sleep(for: .milliseconds(150))
            var shot = (try? await Self.snapshotWindow(window)) ?? fallback
            shot?.window = window
            shot?.isWindow = true
            finish(shot)
        }
    }

    nonisolated static func snapshotWindow(_ window: WindowInfo) async throws -> CapturedShot? {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let scWindow = content.windows.first(where: { $0.windowID == window.id }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return CapturedShot(image: image, scale: scale, globalRect: window.bounds, window: window)
    }

    private func finish(_ shot: CapturedShot?) {
        overlays.forEach { $0.orderOut(nil) }
        overlays.removeAll()
        isActive = false
        var shot = shot
        if shot?.window == nil, let rect = shot?.globalRect { shot?.window = WindowList.window(under: rect, in: windows) }
        windows = []
        let done = completion
        completion = nil
        done?(shot)
    }
}

enum CaptureError: LocalizedError {
    case noDisplay
    var errorDescription: String? { L("No screen found.", "Kein Bildschirm gefunden.") }
}

@MainActor
enum Permissions {
    static func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
        let alert = NSAlert()
        alert.messageText = L("Allow screen recording", "Bildschirmaufnahme erlauben")
        alert.informativeText = L(
            "x-shot needs the “Screen & System Audio Recording” permission. Turn on x-shot in System Settings, then restart x-shot.",
            "x-shot braucht die Berechtigung „Bildschirm- & Systemaudioaufnahme“. Aktiviere x-shot in den Systemeinstellungen und starte x-shot danach neu.")
        alert.addButton(withTitle: L("Open System Settings", "Systemeinstellungen öffnen"))
        alert.addButton(withTitle: L("Cancel", "Abbrechen"))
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
    let selectionView: SelectionView

    init(screen: NSScreen, image: CGImage, windows: [WindowInfo]) {
        selectionView = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size), image: image,
                                      screenFrame: screen.frame, windows: windows)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = selectionView
        makeFirstResponder(selectionView)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class SelectionView: NSView {
    private let image: CGImage
    private let nsImage: NSImage
    private let screenFrame: CGRect
    /// On-screen windows, front to back, global CG coordinates.
    private let windows: [WindowInfo]
    var onFinish: ((CapturedShot?) -> Void)?
    var onWindow: ((WindowInfo, CapturedShot?) -> Void)?
    var onToggleWindowMode: (() -> Void)?
    var windowMode = false { didSet { needsDisplay = true } }
    private var start: NSPoint?
    private var current: NSPoint?
    private var mouse: NSPoint?
    private var finished = false

    init(frame: NSRect, image: CGImage, screenFrame: CGRect, windows: [WindowInfo]) {
        self.image = image
        self.screenFrame = screenFrame
        self.windows = windows
        self.nsImage = NSImage(cgImage: image, size: frame.size)
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Image pixels per view point.
    private var pixelScale: CGFloat { CGFloat(image.width) / max(bounds.width, 1) }

    /// CG global space has its origin at the primary screen's top-left; this view is flipped within its screen.
    private var screenTop: CGFloat { (NSScreen.screens.first?.frame.height ?? screenFrame.height) - screenFrame.maxY }

    /// This screen's origin in CG global space; view and global coordinates differ only by this offset.
    private var globalOrigin: CGPoint { CGPoint(x: screenFrame.minX, y: screenTop) }

    private func viewRect(_ global: CGRect) -> NSRect { global.offsetBy(dx: -globalOrigin.x, dy: -globalOrigin.y) }
    private func globalRect(_ view: NSRect) -> CGRect { view.offsetBy(dx: globalOrigin.x, dy: globalOrigin.y) }

    /// The window under the mouse in window mode (tiny windows such as status widgets are skipped).
    private var hoveredWindow: WindowInfo? {
        guard windowMode, let m = mouse else { return nil }
        let g = CGPoint(x: m.x + globalOrigin.x, y: m.y + globalOrigin.y)
        return windows.first { $0.bounds.contains(g) && $0.bounds.width > 40 && $0.bounds.height > 40 }
    }

    private var selection: NSRect? {
        guard let s = start, let c = current else { return nil }
        return NSRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self))
        super.updateTrackingAreas()
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        nsImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        if windowMode { drawWindowMode(); return }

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
        if selection == nil {
            drawHint(L("Drag: area  ·  Click: whole screen  ·  Space: window",
                       "Ziehen: Bereich  ·  Klick: ganzer Bildschirm  ·  Leertaste: Fenster"))
        }
    }

    private func drawWindowMode() {
        let dim = NSBezierPath(rect: bounds)
        let target = hoveredWindow
        if let w = target { dim.append(NSBezierPath(rect: viewRect(w.bounds))); dim.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(0.35).setFill()
        dim.fill()
        if let w = target {
            let r = viewRect(w.bounds)
            NSColor.systemBlue.withAlphaComponent(0.18).setFill()
            r.fill()
            NSColor.systemBlue.setStroke()
            let border = NSBezierPath(rect: r.insetBy(dx: 1.5, dy: 1.5))
            border.lineWidth = 3
            border.stroke()
            let app = NSRunningApplication(processIdentifier: w.pid)?.localizedName ?? w.owner
            drawLabel("\(app)  ·  \(Int(w.bounds.width)) × \(Int(w.bounds.height))", below: r.intersection(bounds))
        }
        drawHint(L("Click: window  ·  Space: back to area", "Klick: Fenster  ·  Leertaste: zurück zum Bereich"))
    }

    /// Small pill at the bottom of the screen that says what a click or key does.
    private func drawHint(_ text: String) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.9),
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let box = NSRect(x: bounds.midX - size.width / 2 - 14, y: bounds.maxY - size.height - 48,
                         width: size.width + 28, height: size.height + 12)
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        (text as NSString).draw(at: NSPoint(x: box.minX + 14, y: box.minY + 6), withAttributes: attrs)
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
        if window?.isKeyWindow == false { window?.makeKey() } // keys (Space, Esc) follow the mouse across screens
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        mouse = nil // the other screen's overlay takes over
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if windowMode { mouse = point(event); return }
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
        if windowMode {
            mouse = point(event)
            if let w = hoveredWindow {
                guard !finished else { return }
                finished = true
                onWindow?(w, shot(for: viewRect(w.bounds).intersection(bounds)))
            } else {
                finish(bounds) // no window under the mouse (desktop): whole screen
            }
            return
        }
        guard let sel = selection else { return }
        // A plain click (no drag) captures the whole screen.
        finish(sel.width < 4 && sel.height < 4 ? bounds : sel)
    }

    override func rightMouseDown(with event: NSEvent) { finish(nil) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: finish(nil)                                   // Esc
        case 49 where start == nil: onToggleWindowMode?()      // Space (not while dragging)
        default: super.keyDown(with: event)
        }
    }

    private func finish(_ rect: NSRect?) {
        guard !finished else { return }
        finished = true
        onFinish?(rect.flatMap(shot(for:)))
    }

    /// The frozen screen cropped to `rect` (view coordinates).
    private func shot(for rect: NSRect) -> CapturedShot? {
        guard !rect.isEmpty else { return nil }
        let s = pixelScale
        let px = CGRect(x: rect.minX * s, y: rect.minY * s, width: rect.width * s, height: rect.height * s).integral
        guard let cropped = image.cropping(to: px) else { return nil }
        let global = globalRect(rect)
        return CapturedShot(image: cropped, scale: s, globalRect: global)
    }
}
