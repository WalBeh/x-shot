import AppKit

/// Exercise the editor in an offscreen window using only a synthetic bitmap.
@main
struct EditorTests {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        Settings.registerDefaults()
        let defaults = UserDefaults.standard
        defaults.set("Test", forKey: "watermarkText")
        for (i, width) in [3.0, 5, 8, 1.5].enumerated() {
            defaults.set(i, forKey: "strokeSize")
            precondition(Settings.strokeSize == width)
        }
        let ctx = CGContext(data: nil, width: 800, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        let doc = ShotDocument(image: ctx.makeImage()!, scale: 2, baseName: "Test", isWindow: true)
        doc.background = false
        doc.watermark = false
        let editor = EditorWindowController(doc: doc)
        let canvas = editor.canvas, window = editor.window!, root = window.contentView!
        root.layoutSubtreeIfNeeded()
        let bar = root.subviews.compactMap { $0 as? NSStackView }.first!
        func checkBar() {
            root.layoutSubtreeIfNeeded()
            for item in bar.arrangedSubviews where !item.isHidden {
                precondition(item.frame.minX >= 0 && item.frame.maxX <= bar.bounds.width + 1)
                precondition(item.frame.width >= item.fittingSize.width - 1, "Clipped control \(item)")
            }
        }
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat,
                   _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
            root.layoutSubtreeIfNeeded()
            let point = CGPoint(x: (canvas.bounds.midX - 200).rounded() + x / 2,
                                y: (canvas.bounds.midY - 100).rounded() + y / 2)
            let event = NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: flags,
                                           timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: clicks, pressure: 1)!
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            default: canvas.mouseUp(with: event)
            }
        }
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
        }
        func pixels() -> Data { Renderer.export(doc)!.dataProvider!.data! as Data }
        checkBar()
        let rect = CGRect(x: 40, y: 40, width: 200, height: 100)
        let red = Palette.colors[0], blue = Palette.colors[3]
        doc.annotations = [Annotation(shape: .rect(rect), color: red, size: 3)]
        canvas.setTool(.select)
        mouse(.leftMouseDown, 110, 80)
        mouse(.leftMouseUp, 110, 80)
        precondition(canvas.styleTool == .rect && canvas.currentStyle == doc.annotations[0].style)
        let before = pixels()
        canvas.previewColor(blue)
        precondition(canvas.currentStyle.color == red && pixels() == before)
        canvas.previewColor(nil)
        canvas.setColor(blue)
        canvas.setSize(1.5)
        let solid = pixels()
        canvas.setDashed(true)
        precondition(pixels() != solid && doc.annotations[0].style.dashed)
        canvas.setDashed(true)
        canvas.undo(nil)
        precondition(pixels() == solid)
        canvas.redo(nil)
        mouse(.leftMouseDown, 100, 80)
        mouse(.leftMouseUp, 100, 80)
        mouse(.leftMouseDown, 240, 140)
        mouse(.leftMouseDragged, 300, 160, .shift)
        mouse(.leftMouseUp, 300, 160)
        precondition(doc.annotations[0].shape == .rect(CGRect(x: 40, y: 40, width: 260, height: 260)))
        key(124)
        key(126, .shift)
        precondition(doc.annotations[0].bounds(scale: 2).origin == CGPoint(x: 42, y: 20))
        mouse(.leftMouseDown, 100, 100, .option)
        mouse(.leftMouseUp, 100, 100)
        precondition(doc.annotations.count == 1)
        mouse(.leftMouseDown, 100, 100, .option)
        mouse(.leftMouseDragged, 430, 110)
        mouse(.leftMouseDragged, 440, 120)
        mouse(.leftMouseUp, 440, 120)
        precondition(doc.annotations == [doc.annotations[0], doc.annotations[0].offsetBy(dx: 340, dy: 20)])
        canvas.undo(nil)
        precondition(doc.annotations.count == 1)
        canvas.setTool(.counter)
        mouse(.leftMouseDown, 400, 60)
        mouse(.leftMouseUp, 400, 60)
        canvas.setTool(.select)
        mouse(.leftMouseDown, 400, 60, .option)
        mouse(.leftMouseDragged, 500, 60)
        mouse(.leftMouseUp, 500, 60)
        precondition(doc.nextCounter == 3)
        canvas.setTool(.text)
        checkBar()
        mouse(.leftMouseDown, 400, 200)
        let field = canvas.subviews.compactMap { $0 as? NSTextField }.first!
        field.stringValue = "WWiii"
        let picker = bar.arrangedSubviews.compactMap { $0 as? NSPopUpButton }.first!
        picker.selectItem(withTitle: TextFace.mono.title)
        precondition(picker.sendAction(picker.action, to: picker.target))
        canvas.previewColor(red)
        precondition(field.textColor == red && field.font!.isFixedPitch)
        canvas.previewColor(nil)
        canvas.commitText()
        let text = doc.annotations.last!
        precondition(text.style.face == .mono && text.style.color == blue)
        canvas.setTool(.select)
        mouse(.leftMouseDown, 410, 210)
        mouse(.leftMouseUp, 410, 210)
        precondition(canvas.styleTool == .text)
        canvas.setFace(.standard)
        precondition(doc.annotations.last!.bounds(scale: 2) != text.bounds(scale: 2))
        mouse(.leftMouseDown, 410, 210, clicks: 2)
        canvas.setFace(.bold)
        canvas.cancelText()
        precondition(doc.annotations.last!.style.face == .standard)
        canvas.undo(nil)
        precondition(doc.annotations.last == text)
        canvas.setTool(.ellipse)
        mouse(.leftMouseDown, 400, 260)
        mouse(.leftMouseDragged, 600, 340)
        mouse(.leftMouseUp, 600, 340)
        canvas.setTool(.select)
        mouse(.leftMouseDown, 510, 300)
        mouse(.leftMouseUp, 510, 300)
        mouse(.leftMouseDown, 400, 340)
        mouse(.leftMouseDragged, 360, 370)
        mouse(.leftMouseUp, 360, 370)
        precondition(doc.annotations.last!.shape == .ellipse(CGRect(x: 360, y: 260, width: 240, height: 110)))
        canvas.setTool(.arrow)
        mouse(.leftMouseDown, 350, 160)
        mouse(.leftMouseDragged, 750, 160)
        mouse(.leftMouseUp, 750, 160)
        mouse(.leftMouseDown, 550, 160)
        mouse(.leftMouseDragged, 550, 100)
        mouse(.leftMouseUp, 550, 100)
        precondition(doc.annotations.last!.shape == .arrow(CGPoint(x: 350, y: 160), CGPoint(x: 750, y: 160),
                                                            bend: CGPoint(x: 550, y: 100)))
        let dashed = pixels()
        canvas.setDashed(false)
        precondition(pixels() != dashed)
        canvas.undo(nil)
        precondition(pixels() == dashed)
        canvas.setTool(.pen)
        mouse(.leftMouseDown, 350, 380)
        mouse(.leftMouseDragged, 650, 380)
        mouse(.leftMouseUp, 650, 380)
        canvas.setTool(.select)
        mouse(.leftMouseDown, 550, 380)
        mouse(.leftMouseUp, 550, 380)
        let pen = pixels()
        canvas.setDashed(true)
        precondition(canvas.styleTool == .pen && pixels() != pen)
        for tool in Tool.allCases {
            canvas.setTool(tool)
            checkBar()
            precondition(bar.arrangedSubviews.compactMap { $0 as? NSPopUpButton }.contains { !$0.isHidden } == (tool == .text))
        }
        print("Editor tests passed (\(Lang.isGerman ? "DE" : "EN"), toolbar width \(bar.bounds.width))")
    }
}
