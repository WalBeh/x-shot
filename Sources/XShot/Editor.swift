import AppKit

/// Annotation window: toolbar on top, canvas below.
@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    let doc: ShotDocument
    let canvas: CanvasView
    var onClose: ((EditorWindowController) -> Void)?

    private var toolControl: NSSegmentedControl!
    private var sizeControl: NSSegmentedControl!
    private var lineControl: NSSegmentedControl!
    private let fontControl = NSPopUpButton()
    private let colors = NSStackView()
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

        colors.spacing = 4
        for (i, c) in Palette.colors.enumerated() {
            let swatch = ColorSwatch(color: c, tag: i, target: self, action: #selector(colorChanged(_:)))
            swatch.toolTip = "\(Palette.names[i])  (\(i + 1))"
            swatch.setAccessibilityLabel(Palette.names[i])
            swatch.onPreview = { [weak canvas] in canvas?.previewColor($0) }
            swatches.append(swatch)
            colors.addArrangedSubview(swatch)
        }

        let sizes = NSSegmentedControl(labels: ["XS", "S", "M", "L"], trackingMode: .selectOne,
                                       target: self, action: #selector(sizeChanged(_:)))
        sizes.toolTip = L("Size", "Größe")
        sizes.setToolTip(L("Extra thin", "Dünn"), forSegment: 0)
        sizeControl = sizes

        let samples = [L("Solid", "Durchgezogen"), L("Dashed", "Gestrichelt")]
        let images = samples.enumerated().map { index, label in
            let image = NSImage(size: NSSize(width: 22, height: 12), flipped: false) { _ in
                let path = NSBezierPath()
                path.move(to: NSPoint(x: 0, y: 6))
                path.line(to: NSPoint(x: 22, y: 6))
                path.lineWidth = 2
                if index == 1 { path.setLineDash([6, 2], count: 2, phase: 0) }
                NSColor.black.setStroke()
                path.stroke()
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = label
            return image
        }
        let lines = NSSegmentedControl(images: images, trackingMode: .selectOne,
                                       target: self, action: #selector(lineChanged(_:)))
        for (i, label) in samples.enumerated() { lines.setToolTip(label, forSegment: i) }
        lineControl = lines

        fontControl.addItems(withTitles: TextFace.allCases.map(\.title))
        fontControl.toolTip = L("Font", "Schrift")
        fontControl.target = self
        fontControl.action = #selector(fontChanged(_:))
        for control in [sizes, lines, fontControl] as [NSControl] {
            control.refusesFirstResponder = true
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        var items: [NSView] = [tools, colors, sizes, lines, fontControl, spacer]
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
        bar.spacing = 8
        bar.detachesHiddenViews = true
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
        // Reserve room for the wider of the two context controls even on a small capture.
        func toolbarWidth() -> CGFloat {
            ceil(bar.fittingSize.width - min(lines.fittingSize.width, fontControl.fittingSize.width) - bar.spacing)
        }
        if toolbarWidth() > 960 {
            for case let control as NSControl in items { control.controlSize = .small }
        }
        window?.minSize.width = max(780, toolbarWidth())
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
    }

    @objc private func sizeChanged(_ sender: NSSegmentedControl) {
        canvas.setSize(Palette.displaySizes[sender.selectedSegment])
    }

    @objc private func lineChanged(_ sender: NSSegmentedControl) {
        canvas.setDashed(sender.selectedSegment == 1)
    }

    @objc private func fontChanged(_ sender: NSPopUpButton) {
        canvas.setFace(TextFace.allCases[sender.indexOfSelectedItem])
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
        let context = canvas.styleTool, style = canvas.currentStyle
        colors.isHidden = context == .pixelate
        sizeControl.isHidden = context == .pixelate || context == .highlight
        sizeControl.selectedSegment = Palette.displaySizes.firstIndex(of: style.size) ?? 2
        lineControl.isHidden = !context.hasStroke
        lineControl.selectedSegment = style.dashed ? 1 : 0
        fontControl.isHidden = context != .text
        fontControl.selectItem(withTitle: style.face.title)
        for s in swatches { s.isCurrent = Palette.colors[s.tag] == style.color }
    }

    func windowDidResignKey(_ notification: Notification) { canvas.previewColor(nil) }

    func windowWillClose(_ notification: Notification) {
        canvas.cancelText()
        onClose?(self)
    }
}

// MARK: - Color swatch

final class ColorSwatch: NSButton {
    private let swatchColor: NSColor
    var onPreview: ((NSColor?) -> Void)?
    var isCurrent = false { didSet { needsDisplay = true } }

    init(color: NSColor, tag: Int, target: AnyObject, action: Selector) {
        swatchColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        refusesFirstResponder = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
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

    override func mouseEntered(with event: NSEvent) { onPreview?(swatchColor) }
    override func mouseExited(with event: NSEvent) { onPreview?(nil) }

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
    private var defaults = AnnotationStyle(color: Settings.strokeColor, size: Settings.strokeSize)
    private var preview: NSColor?

    private var selection: Annotation? {
        guard let i = selected, doc.annotations.indices.contains(i) else { return nil }
        return doc.annotations[i]
    }
    var styleTool: Tool { textField != nil ? .text : selection?.tool ?? tool }
    var currentStyle: AnnotationStyle { textField != nil ? textStyle : selection?.style ?? defaults }

    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    private var draft: Annotation?
    private var selected: Int? {
        didSet {
            preview = nil
            needsDisplay = true
            onStateChange?()
        }
    }
    private var dragStart: CGPoint?
    private var dragSnapshot: [Annotation]?
    private var dragOriginal: Annotation?
    private var duplicateOnDrag = false
    /// An arrow endpoint/bend or a corner of a rectangle/ellipse.
    private var dragHandle: Int?

    private var textField: NSTextField?
    private var textOrigin: CGPoint = .zero
    private var textEditingIndex: Int?
    private var textStyle = AnnotationStyle(color: Settings.strokeColor, size: Settings.strokeSize)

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
            var visible = a
            if i == selected, let preview { visible.style.color = preview }
            Renderer.draw(visible, base: doc.image, scale: doc.scale)
        }
        if let draft { Renderer.draw(draft, base: doc.image, scale: doc.scale) }
        if doc.watermark, !doc.background, !Settings.watermarkText.isEmpty {
            Renderer.drawWatermark(Settings.watermarkText, imageSize: doc.pixelSize, scale: doc.scale)
        }
        if let a = selection, let handles = handles(for: a) {
            for (i, h) in handles.enumerated() {
                let bend = a.tool == .arrow && i == 2
                let r = (bend ? 7 : 5.5) / zoom
                let dot = NSBezierPath(ovalIn: CGRect(x: h.x - r, y: h.y - r, width: 2 * r, height: 2 * r))
                (bend ? NSColor.white : NSColor.white.withAlphaComponent(0.85)).setFill()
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
        updateTextAppearance()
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

    func previewColor(_ color: NSColor?) {
        guard preview != color, styleTool != .pixelate, selected != nil || textField != nil else { return }
        preview = color
        updateTextAppearance()
        needsDisplay = true
    }

    private func changeStyle<T>(_ key: WritableKeyPath<AnnotationStyle, T>, to value: T) {
        preview = nil
        defaults[keyPath: key] = value
        if textField != nil {
            textStyle[keyPath: key] = value
            updateTextAppearance()
        } else if let i = selected {
            var style = doc.annotations[i].style
            style[keyPath: key] = value
            if style != doc.annotations[i].style {
                pushUndo()
                doc.annotations[i].style = style
            }
        }
        needsDisplay = true
        onStateChange?()
    }

    func setColor(_ color: NSColor) {
        guard styleTool != .pixelate else { return }
        changeStyle(\.color, to: color)
        Settings.strokeColor = color
    }

    func setSize(_ size: CGFloat) {
        guard styleTool != .pixelate, styleTool != .highlight else { return }
        changeStyle(\.size, to: size)
        Settings.strokeSize = size
    }

    func setDashed(_ dashed: Bool) {
        if styleTool.hasStroke { changeStyle(\.dashed, to: dashed) }
    }

    func setFace(_ face: TextFace) {
        if styleTool == .text { changeStyle(\.face, to: face) }
    }

    private func add(_ a: Annotation) {
        pushUndo()
        doc.annotations.append(a)
        selected = nil
        needsDisplay = true
    }

    private func pushUndo(_ before: [Annotation]? = nil) {
        undoStack.append(before ?? doc.annotations)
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
                if d <= tolerance + a.style.size * doc.scale { return i }
            } else if a.bounds(scale: doc.scale).insetBy(dx: -tolerance, dy: -tolerance).contains(p) {
                return i
            }
        }
        return nil
    }

    private func handles(for a: Annotation) -> [CGPoint]? {
        switch a.shape {
        case let .arrow(s, e, bend):
            return [s, e, ArrowGeometry.middle(s, e, bend: bend)]
        case let .rect(r), let .ellipse(r):
            // Clockwise, so the opposite corner is two positions away.
            return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                    CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        default: return nil
        }
    }

    private func handle(at p: CGPoint) -> Int? {
        guard let a = selection, let points = handles(for: a) else { return nil }
        func distance(_ i: Int) -> CGFloat { hypot(points[i].x - p.x, points[i].y - p.y) }
        let reach = 10 / zoom
        if a.tool == .arrow, distance(2) <= reach { return 2 }
        guard let i = points.indices.min(by: { distance($0) < distance($1) }), distance(i) <= reach else { return nil }
        return i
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

        let duplicate = tool == .select && event.modifierFlags.contains(.option)
        if !duplicate, let h = handle(at: p) {
            dragHandle = h
            dragStart = p
            dragSnapshot = doc.annotations
            dragOriginal = selection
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
                duplicateOnDrag = duplicate
            }
        case .text:
            if let i = hit(p), isText(i) { beginText(at: p, editing: i) } else { beginText(at: p, editing: nil) }
        case .counter:
            add(Annotation(shape: .counter(doc.nextCounter, p), style: defaults))
        default:
            selected = nil
            dragStart = p
            draft = Annotation(shape: shape(from: p, to: p, constrain: false), style: defaults)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let p = imagePoint(event)
        if let h = dragHandle, let s = selected, let original = dragOriginal,
           case let .arrow(a, b, bend) = original.shape {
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
        } else if let h = dragHandle, let s = selected, let original = dragOriginal,
                  let corners = handles(for: original) {
            let fixed = corners[(h + 2) % 4]
            let target = CGPoint(x: corners[h].x + p.x - start.x, y: corners[h].y + p.y - start.y)
            var resized = original
            resized.shape = shape(from: fixed, to: target, constrain: event.modifierFlags.contains(.shift), using: original.tool)
            if resized.isMeaningful { doc.annotations[s] = resized }
        } else if tool == .select, let s = selected, var original = dragOriginal {
            var index = s
            if duplicateOnDrag {
                guard p != start else { return }
                if case let .counter(_, center) = original.shape { original.shape = .counter(doc.nextCounter, center) }
                dragOriginal = original
                duplicateOnDrag = false
                index = doc.annotations.count
                doc.annotations.append(original)
                selected = index
            }
            doc.annotations[index] = original.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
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
        if let snapshot = dragSnapshot, snapshot != doc.annotations { pushUndo(snapshot) }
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
        duplicateOnDrag = false
        needsDisplay = true
    }

    /// Shape for the current tool between two points. Shift = square/circle or 45° arrow.
    private func shape(from a: CGPoint, to b: CGPoint, constrain: Bool, using source: Tool? = nil) -> Annotation.Shape {
        func box() -> CGRect {
            var dx = b.x - a.x, dy = b.y - a.y
            if constrain {
                let m = max(abs(dx), abs(dy))
                dx = copysign(m, dx)
                dy = copysign(m, dy)
            }
            return CGRect(x: min(a.x, a.x + dx), y: min(a.y, a.y + dy), width: abs(dx), height: abs(dy))
        }
        switch source ?? tool {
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
        if let i = selected, textField == nil, dragStart == nil,
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           (123...126).contains(event.keyCode) {
            let step = doc.scale * (event.modifierFlags.contains(.shift) ? 10 : 1)
            let dx: CGFloat = event.keyCode == 123 ? -step : (event.keyCode == 124 ? step : 0)
            let dy: CGFloat = event.keyCode == 126 ? -step : (event.keyCode == 125 ? step : 0)
            pushUndo()
            doc.annotations[i] = doc.annotations[i].offsetBy(dx: dx, dy: dy)
            needsDisplay = true
            return
        }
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
        selected = nil
        var style = defaults
        if let i = index, case let .text(s, o) = doc.annotations[i].shape {
            origin = o
            string = s
            style = doc.annotations[i].style
        }

        let field = NSTextField(string: string)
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
        updateTextAppearance()
        onStateChange?()
        window?.makeFirstResponder(field)
        needsDisplay = true
    }

    private func updateTextAppearance() {
        guard let field = textField else { return }
        let color = preview ?? textStyle.color
        field.textColor = color
        field.backgroundColor = color.contrasting.withAlphaComponent(0.55)
        field.font = textStyle.face.font(at: Renderer.fontSize(for: textStyle.size) * doc.scale * zoom)
        layoutTextField()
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
            edited.style = textStyle
            if s.isEmpty {
                pushUndo()
                doc.annotations.remove(at: i)
                selected = nil // the index would now point at another annotation, or past the end
            } else if edited != doc.annotations[i] {
                pushUndo()
                doc.annotations[i] = edited
            }
        } else if !s.isEmpty {
            add(Annotation(shape: .text(s, textOrigin), style: textStyle))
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
        preview = nil
        onStateChange?()
    }
}
