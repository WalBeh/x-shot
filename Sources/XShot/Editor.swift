import AppKit

/// Annotation window: toolbar on top, canvas below.
@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    let doc: ShotDocument
    let canvas: CanvasView
    var onClose: ((EditorWindowController) -> Void)?

    private var toolControl: NSSegmentedControl!
    private var sizeControl: NSSegmentedControl!
    private var swatches: [ColorSwatch] = []

    init(doc: ShotDocument) {
        self.doc = doc
        self.canvas = CanvasView(doc: doc)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = doc.baseName
        window.minSize = NSSize(width: 780, height: 320)
        window.collectionBehavior = [.moveToActiveSpace]
        super.init(window: window)
        window.delegate = self

        buildContent()
        sizeWindow()
        canvas.onStateChange = { [weak self] in self?.syncToolbar() }
        canvas.onDone = { [weak self] in self?.done() }
        canvas.onCancel = { [weak self] in self?.close() }
        canvas.onCopy = { [weak self] in self?.copyOnly() }
        syncToolbar()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildContent() {
        let tools = NSSegmentedControl(images: Tool.allCases.map(\.image), trackingMode: .selectOne,
                                       target: self, action: #selector(toolChanged(_:)))
        for (i, t) in Tool.allCases.enumerated() {
            tools.setToolTip("\(t.title)  (\(t.key.uppercased()))", forSegment: i)
        }
        toolControl = tools

        let colors = NSStackView()
        colors.spacing = 4
        for (i, c) in Palette.colors.enumerated() {
            let swatch = ColorSwatch(color: c, tag: i, target: self, action: #selector(colorChanged(_:)))
            swatch.toolTip = "\(Palette.names[i])  (\(i + 1))"
            swatches.append(swatch)
            colors.addArrangedSubview(swatch)
        }

        let sizes = NSSegmentedControl(labels: ["S", "M", "L"], trackingMode: .selectOne,
                                       target: self, action: #selector(sizeChanged(_:)))
        sizes.toolTip = L("Line width", "Strichstärke")
        sizeControl = sizes

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        var items: [NSView] = [tools, colors, sizes, spacer]
        if doc.isWindow {
            let box = NSButton(checkboxWithTitle: L("Background", "Hintergrund"), target: self, action: #selector(backgroundChanged(_:)))
            box.toolTip = L("Window on a gradient with margin and shadow, for sharing", "Fenster auf Verlauf mit Rand und Schatten, zum Teilen")
            box.state = doc.background ? .on : .off
            items.append(box)
        }
        if !Settings.watermarkText.isEmpty {
            let box = NSButton(checkboxWithTitle: L("Watermark", "Wasserzeichen"), target: self, action: #selector(watermarkChanged(_:)))
            box.state = doc.watermark ? .on : .off
            items.append(box)
        }
        let cancel = NSButton(title: L("Discard", "Verwerfen"), target: self, action: #selector(cancelAction))
        cancel.toolTip = L("Close and discard annotations (Esc). The capture stays on the clipboard.", "Schließen, Annotationen verwerfen (Esc). Die Aufnahme bleibt in der Zwischenablage.")
        let done = NSButton(title: L("Done", "Fertig"), target: self, action: #selector(doneAction))
        done.bezelColor = .controlAccentColor
        done.toolTip = L("Copy, save, close (⏎)   ·   Copy only: ⌘C", "Kopieren, speichern, schließen (⏎)   ·   Nur kopieren: ⌘C")
        items += [cancel, done]

        let bar = NSStackView(views: items)
        bar.orientation = .horizontal
        bar.spacing = 12
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        bar.translatesAutoresizingMaskIntoConstraints = false
        canvas.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView()
        root.addSubview(bar)
        root.addSubview(canvas)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: root.topAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: bar.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        window?.contentView = root
    }

    /// Window sized to the image (1:1 if it fits), on the screen with the mouse.
    private func sizeWindow() {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let pad = 2 * doc.backdropPadding / doc.scale
        let ps = CGSize(width: doc.pointSize.width + pad, height: doc.pointSize.height + pad)
        let w = min(max(window.minSize.width, ps.width + 32), visible.width * 0.92)
        let h = min(max(window.minSize.height, ps.height + 32 + 44), visible.height * 0.92)
        window.setContentSize(NSSize(width: w, height: h))
        let f = window.frame
        window.setFrameOrigin(NSPoint(x: visible.midX - f.width / 2, y: visible.midY - f.height / 2))
    }

    // MARK: Actions

    @objc private func toolChanged(_ sender: NSSegmentedControl) {
        canvas.setTool(Tool.allCases[sender.selectedSegment])
        window?.makeFirstResponder(canvas)
    }

    @objc private func colorChanged(_ sender: NSButton) {
        canvas.setColor(Palette.colors[sender.tag])
        window?.makeFirstResponder(canvas)
    }

    @objc private func sizeChanged(_ sender: NSSegmentedControl) {
        canvas.setSize(Palette.sizes[sender.selectedSegment])
        window?.makeFirstResponder(canvas)
    }

    @objc private func backgroundChanged(_ sender: NSButton) {
        doc.background = sender.state == .on
        Settings.windowBackground = doc.background
        canvas.needsDisplay = true
        window?.makeFirstResponder(canvas)
    }

    @objc private func watermarkChanged(_ sender: NSButton) {
        doc.watermark = sender.state == .on
        canvas.needsDisplay = true
        window?.makeFirstResponder(canvas)
    }

    @objc private func doneAction() { done() }
    @objc private func cancelAction() { close() }

    func done() {
        canvas.commitText()
        doc.refreshName() // pixelating drops text-derived name parts
        Output.deliver(doc)
        close()
    }

    func copyOnly() {
        canvas.commitText()
        Output.copy(doc) // clipboard only, as the tooltip says; ⏎ / Done saves
        Feedback.shutter()
    }

    private func syncToolbar() {
        toolControl.selectedSegment = Tool.allCases.firstIndex(of: canvas.tool) ?? 0
        sizeControl.selectedSegment = Palette.sizes.firstIndex(of: canvas.size) ?? 1
        for s in swatches { s.isCurrent = Palette.colors[s.tag] == canvas.color }
    }

    func windowWillClose(_ notification: Notification) {
        canvas.cancelText()
        onClose?(self)
    }
}

// MARK: - Color swatch

final class ColorSwatch: NSButton {
    private let swatchColor: NSColor
    var isCurrent = false { didSet { needsDisplay = true } }

    init(color: NSColor, tag: Int, target: AnyObject, action: Selector) {
        swatchColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        self.tag = tag
        self.target = target
        self.action = action
        title = ""
        isBordered = false
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 22).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4))
        swatchColor.setFill()
        dot.fill()
        NSColor.separatorColor.setStroke()
        dot.lineWidth = 1
        dot.stroke()
        if isCurrent {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 2
            NSColor.controlAccentColor.setStroke()
            ring.stroke()
        }
    }
}

// MARK: - Canvas

@MainActor
final class CanvasView: NSView, NSTextFieldDelegate, NSMenuItemValidation {
    let doc: ShotDocument
    private let nsImage: NSImage

    var onStateChange: (() -> Void)?
    var onDone: (() -> Void)?
    var onCancel: (() -> Void)?
    var onCopy: (() -> Void)?

    private(set) var tool: Tool = .arrow
    private(set) var color: NSColor = Settings.strokeColor
    private(set) var size: CGFloat = Settings.strokeSize

    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    private var draft: Annotation?
    private var selected: Int?
    private var dragStart: CGPoint?
    private var dragSnapshot: [Annotation]?
    private var dragOriginal: Annotation?
    private var moved = false
    /// Arrow handle being dragged: 0 = start, 1 = tip, 2 = bend (middle).
    private var dragHandle: Int?

    private var textField: NSTextField?
    private var textOrigin: CGPoint = .zero
    private var textEditingIndex: Int?
    private var textStyle: (color: NSColor, size: CGFloat) = (Settings.strokeColor, Settings.strokeSize)

    init(doc: ShotDocument) {
        self.doc = doc
        self.nsImage = NSImage(cgImage: doc.image, size: doc.pointSize)
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Geometry (view points <-> image pixels)

    /// Where the image (the window, if a backdrop is shown) sits in the view.
    private var imageRect: CGRect {
        let ps = doc.pointSize
        let pad = 2 * doc.backdropPadding / doc.scale
        let total = CGSize(width: ps.width + pad, height: ps.height + pad)
        let avail = bounds.insetBy(dx: 16, dy: 16)
        guard ps.width > 0, ps.height > 0, avail.width > 0, avail.height > 0 else { return .zero }
        let f = min(1, avail.width / total.width, avail.height / total.height)
        let w = (ps.width * f).rounded(), h = (ps.height * f).rounded()
        return CGRect(x: (bounds.midX - w / 2).rounded(), y: (bounds.midY - h / 2).rounded(), width: w, height: h)
    }

    /// The backdrop around the window (equal to imageRect without backdrop).
    private var backdropRect: CGRect {
        let p = doc.backdropPadding * zoom
        return imageRect.insetBy(dx: -p, dy: -p)
    }

    /// View points per image pixel.
    private var zoom: CGFloat {
        let r = imageRect
        return r.width > 0 ? r.width / CGFloat(doc.image.width) : 1
    }

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        let r = imageRect, z = zoom
        let x = (p.x - r.minX) / z, y = (p.y - r.minY) / z
        return CGPoint(x: min(max(x, 0), CGFloat(doc.image.width)), y: min(max(y, 0), CGFloat(doc.image.height)))
    }

    private func viewPoint(_ p: CGPoint) -> NSPoint {
        let r = imageRect
        return NSPoint(x: r.minX + p.x * zoom, y: r.minY + p.y * zoom)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.13, alpha: 1).setFill()
        bounds.fill()
        let r = imageRect
        guard r.width > 0, let ctx = NSGraphicsContext.current?.cgContext else { return }

        NSGraphicsContext.current?.imageInterpolation = .high
        if doc.background {
            Backdrop.drawGradient(in: backdropRect)
            ctx.saveGState()
            Backdrop.setWindowShadow(ctx, scale: doc.scale * zoom)
            nsImage.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            ctx.restoreGState()
            if doc.watermark, !Settings.watermarkText.isEmpty {
                let b = backdropRect
                ctx.saveGState()
                ctx.translateBy(x: b.minX, y: b.minY)
                ctx.scaleBy(x: zoom, y: zoom)
                Renderer.drawWatermark(Settings.watermarkText, imageSize: CGSize(width: b.width / zoom, height: b.height / zoom),
                                       scale: doc.scale)
                ctx.restoreGState()
            }
        } else {
            nsImage.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }

        ctx.saveGState()
        ctx.clip(to: r)
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: zoom, y: zoom)
        for (i, a) in doc.annotations.enumerated() where i != textEditingIndex {
            Renderer.draw(a, base: doc.image, scale: doc.scale)
        }
        if let draft { Renderer.draw(draft, base: doc.image, scale: doc.scale) }
        if doc.watermark, !doc.background, !Settings.watermarkText.isEmpty {
            Renderer.drawWatermark(Settings.watermarkText, imageSize: doc.pixelSize, scale: doc.scale)
        }
        if let s = selected, s < doc.annotations.count, let handles = arrowHandles(s) {
            for (i, h) in handles.enumerated() {
                let r = (i == 2 ? 7 : 5.5) / zoom
                let dot = NSBezierPath(ovalIn: CGRect(x: h.x - r, y: h.y - r, width: 2 * r, height: 2 * r))
                (i == 2 ? NSColor.white : NSColor.white.withAlphaComponent(0.85)).setFill()
                dot.fill()
                dot.lineWidth = 1.5 / zoom
                NSColor.black.withAlphaComponent(0.7).setStroke()
                dot.stroke()
            }
        } else if let s = selected, s < doc.annotations.count {
            let b = doc.annotations[s].bounds(scale: doc.scale).insetBy(dx: -6 / zoom, dy: -6 / zoom)
            let path = NSBezierPath(rect: b)
            path.lineWidth = 1.5 / zoom
            NSColor.black.withAlphaComponent(0.6).setStroke()
            path.stroke()
            path.setLineDash([5 / zoom, 4 / zoom], count: 2, phase: 0)
            NSColor.white.setStroke()
            path.stroke()
        }
        ctx.restoreGState()
    }

    override func resetCursorRects() {
        let cursor: NSCursor = switch tool {
        case .select: .arrow
        case .text: .iBeam
        default: .crosshair
        }
        addCursorRect(imageRect, cursor: cursor)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutTextField()
        window?.invalidateCursorRects(for: self)
    }

    // MARK: State

    func setTool(_ t: Tool) {
        commitText()
        tool = t
        if t != .select { selected = nil }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        onStateChange?()
    }

    func setColor(_ c: NSColor) {
        color = c
        Settings.strokeColor = c
        if let s = selected, s < doc.annotations.count {
            pushUndo()
            doc.annotations[s].color = c
        }
        textField?.textColor = c
        textStyle.color = c
        needsDisplay = true
        onStateChange?()
    }

    func setSize(_ s: CGFloat) {
        size = s
        Settings.strokeSize = s
        if let i = selected, i < doc.annotations.count {
            pushUndo()
            doc.annotations[i].size = s
        }
        // Also applies to text being typed, like the colour does.
        textStyle.size = s
        if let field = textField {
            field.font = NSFont.systemFont(ofSize: Renderer.fontSize(for: s) * doc.scale * zoom, weight: .bold)
            layoutTextField()
        }
        needsDisplay = true
        onStateChange?()
    }

    private func add(_ a: Annotation) {
        pushUndo()
        doc.annotations.append(a)
        selected = nil
        needsDisplay = true
    }

    private func pushUndo() {
        undoStack.append(doc.annotations)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func deleteSelection() {
        guard let s = selected, s < doc.annotations.count else { return }
        pushUndo()
        doc.annotations.remove(at: s)
        selected = nil
        needsDisplay = true
    }

    // Responder-chain actions (wired through the main menu).

    @objc func undo(_ sender: Any?) {
        commitText()
        guard let last = undoStack.popLast() else { NSSound.beep(); return }
        redoStack.append(doc.annotations)
        doc.annotations = last
        selected = nil
        needsDisplay = true
    }

    @objc func redo(_ sender: Any?) {
        commitText()
        guard let next = redoStack.popLast() else { NSSound.beep(); return }
        undoStack.append(doc.annotations)
        doc.annotations = next
        selected = nil
        needsDisplay = true
    }

    @objc func copy(_ sender: Any?) { onCopy?() }
    @objc func delete(_ sender: Any?) { deleteSelection() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(undo(_:)) { return !undoStack.isEmpty }
        if item.action == #selector(redo(_:)) { return !redoStack.isEmpty }
        return true
    }

    // MARK: Mouse

    private func hit(_ p: CGPoint) -> Int? {
        let tolerance = 8 / zoom
        for i in doc.annotations.indices.reversed() {
            let a = doc.annotations[i]
            if case let .arrow(s, e, bend) = a.shape {
                let points = ArrowGeometry.points(s, e, bend: bend)
                let d = zip(points, points.dropFirst()).map { distance(p, toSegment: $0.0, $0.1) }.min() ?? .infinity
                if d <= tolerance + a.size * doc.scale { return i }
            } else if a.bounds(scale: doc.scale).insetBy(dx: -tolerance, dy: -tolerance).contains(p) {
                return i
            }
        }
        return nil
    }

    /// Start, tip and bend handle of the selected arrow (nil if annotation `i` is no arrow).
    private func arrowHandles(_ i: Int) -> [CGPoint]? {
        guard case let .arrow(s, e, bend) = doc.annotations[i].shape else { return nil }
        return [s, e, ArrowGeometry.middle(s, e, bend: bend)]
    }

    private func arrowHandle(at p: CGPoint) -> Int? {
        guard let s = selected, s < doc.annotations.count, let handles = arrowHandles(s) else { return nil }
        let reach = 10 / zoom
        // Bend handle first: on a short arrow the handles overlap, and bending is the point.
        return [2, 1, 0].first { hypot(handles[$0].x - p.x, handles[$0].y - p.y) <= reach }
    }

    private func isText(_ i: Int) -> Bool {
        if case .text = doc.annotations[i].shape { return true }
        return false
    }

    override func mouseDown(with event: NSEvent) {
        if textField != nil {
            commitText()
            if tool == .text { return }
        }
        window?.makeFirstResponder(self)
        let p = imagePoint(event)

        if let h = arrowHandle(at: p), let s = selected {
            dragHandle = h
            dragStart = p
            dragSnapshot = doc.annotations
            dragOriginal = doc.annotations[s]
            moved = false
            return
        }

        if event.clickCount == 2, let i = hit(p), isText(i) {
            beginText(at: p, editing: i)
            return
        }

        switch tool {
        case .select:
            selected = hit(p)
            if let s = selected {
                dragStart = p
                dragSnapshot = doc.annotations
                dragOriginal = doc.annotations[s]
                moved = false
            }
        case .text:
            if let i = hit(p), isText(i) { beginText(at: p, editing: i) } else { beginText(at: p, editing: nil) }
        case .counter:
            add(Annotation(shape: .counter(doc.nextCounter, p), color: color, size: size))
        default:
            selected = nil
            dragStart = p
            draft = Annotation(shape: shape(from: p, to: p, constrain: false), color: color, size: size)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let p = imagePoint(event)
        if let h = dragHandle, let s = selected, let original = dragOriginal,
           case let .arrow(a, b, bend) = original.shape {
            moved = true
            var shape: Annotation.Shape
            switch h {
            case 0: shape = .arrow(p, b, bend: bend)
            case 1: shape = .arrow(a, p, bend: bend)
            default:
                // Close to the straight line snaps back to straight.
                let straight = distance(p, toSegment: a, b) < 6 / zoom
                shape = .arrow(a, b, bend: straight ? nil : p)
            }
            doc.annotations[s].shape = shape
        } else if tool == .select, let s = selected, let original = dragOriginal {
            moved = true
            doc.annotations[s] = original.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
        } else if var d = draft {
            if case var .pen(points) = d.shape {
                points.append(p)
                d.shape = .pen(points)
            } else {
                d.shape = shape(from: start, to: p, constrain: event.modifierFlags.contains(.shift))
            }
            draft = d
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if tool == .select || dragHandle != nil, moved, let snapshot = dragSnapshot {
            undoStack.append(snapshot)
            redoStack.removeAll()
        }
        if let d = draft, d.isMeaningful {
            add(d)
            // Keep a new arrow selected so its handles show: drag the middle one to bend it.
            if case .arrow = d.shape { selected = doc.annotations.count - 1 }
        }
        draft = nil
        dragHandle = nil
        dragStart = nil
        dragSnapshot = nil
        dragOriginal = nil
        moved = false
        needsDisplay = true
    }

    /// Shape for the current tool between two points. Shift = square/circle or 45° arrow.
    private func shape(from a: CGPoint, to b: CGPoint, constrain: Bool) -> Annotation.Shape {
        func box() -> CGRect {
            var dx = b.x - a.x, dy = b.y - a.y
            if constrain {
                let m = max(abs(dx), abs(dy))
                dx = copysign(m, dx)
                dy = copysign(m, dy)
            }
            return CGRect(x: min(a.x, a.x + dx), y: min(a.y, a.y + dy), width: abs(dx), height: abs(dy))
        }
        switch tool {
        case .arrow:
            guard constrain else { return .arrow(a, b, bend: nil) }
            let step = CGFloat.pi / 4
            let angle = (atan2(b.y - a.y, b.x - a.x) / step).rounded() * step
            let length = hypot(b.x - a.x, b.y - a.y)
            return .arrow(a, CGPoint(x: a.x + cos(angle) * length, y: a.y + sin(angle) * length), bend: nil)
        case .ellipse: return .ellipse(box())
        case .highlight: return .highlight(box())
        case .pixelate: return .pixelate(box())
        case .pen: return .pen([a, b])
        default: return .rect(box())
        }
    }

    private func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: // return, enter
            onDone?()
            return
        case 53: // esc
            if selected != nil { selected = nil; needsDisplay = true } else { onCancel?() }
            return
        case 51, 117: // delete, forward delete
            deleteSelection()
            return
        default:
            break
        }
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty, let ch = event.charactersIgnoringModifiers?.lowercased() else {
            super.keyDown(with: event)
            return
        }
        if let t = Tool.allCases.first(where: { $0.key == ch }) {
            setTool(t)
        } else if let n = Int(ch), (1...Palette.colors.count).contains(n) {
            setColor(Palette.colors[n - 1])
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: Text editing

    private func beginText(at p: CGPoint, editing index: Int?) {
        commitText()
        var origin = p, string = ""
        var style = (color: color, size: size)
        if let i = index, case let .text(s, o) = doc.annotations[i].shape {
            origin = o
            string = s
            style = (doc.annotations[i].color, doc.annotations[i].size)
        }

        let field = NSTextField(string: string)
        field.font = NSFont.systemFont(ofSize: Renderer.fontSize(for: style.size) * doc.scale * zoom, weight: .bold)
        field.textColor = style.color
        field.backgroundColor = style.color.contrasting.withAlphaComponent(0.55)
        field.drawsBackground = true
        field.isBordered = false
        field.focusRingType = .none
        field.placeholderString = "Text"
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self
        addSubview(field)

        textField = field
        textOrigin = origin
        textEditingIndex = index
        textStyle = style
        layoutTextField()
        window?.makeFirstResponder(field)
        needsDisplay = true
    }

    private func layoutTextField() {
        guard let field = textField else { return }
        field.sizeToFit()
        var frame = field.frame
        frame.size.width = max(frame.width + 12, 60)
        let v = viewPoint(textOrigin)
        frame.origin = NSPoint(x: v.x - 2, y: v.y - 1)
        field.frame = frame
    }

    func controlTextDidChange(_ obj: Notification) { layoutTextField() }
    func controlTextDidEndEditing(_ obj: Notification) { commitText() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { commitText(); return true }
        if selector == #selector(NSResponder.cancelOperation(_:)) { cancelText(); return true }
        return false
    }

    func commitText() {
        guard let field = textField else { return }
        let s = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let index = textEditingIndex
        endTextEditing(field)
        if let i = index, i < doc.annotations.count {
            var edited = doc.annotations[i]
            edited.shape = .text(s, textOrigin)
            edited.color = textStyle.color
            edited.size = textStyle.size
            if s.isEmpty {
                pushUndo()
                doc.annotations.remove(at: i)
                selected = nil // the index would now point at another annotation, or past the end
            } else if edited != doc.annotations[i] {
                pushUndo()
                doc.annotations[i] = edited
            }
        } else if !s.isEmpty {
            add(Annotation(shape: .text(s, textOrigin), color: textStyle.color, size: textStyle.size))
        }
        needsDisplay = true
    }

    func cancelText() {
        guard let field = textField else { return }
        endTextEditing(field)
        needsDisplay = true
    }

    private func endTextEditing(_ field: NSTextField) {
        textField = nil
        textEditingIndex = nil
        window?.makeFirstResponder(self)
        field.removeFromSuperview()
    }
}
