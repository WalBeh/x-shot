import AppKit
import CoreImage
import ScreenCaptureKit

/// Steps (⌃6, S): while it runs, every click inside the area becomes one picture of the area as it looked just
/// before the click. The pictures go into one folder; what happens with them is up to the user, in Finder.
///
/// Clicks come from a global mouse monitor. macOS delivers mouse clicks (unlike keystrokes) to it without the
/// Accessibility or Input Monitoring permission. The picture comes from a running screen stream, not from a
/// screenshot taken after the click, which would already show the menu the click opened: the stream keeps its
/// last few frames, and a click takes the newest one that was on screen before it.
final class StepRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// A click and the area just before it. `point` is in image pixels, origin top-left; nil for the picture
    /// taken when the run stops (no click, so no marker).
    struct Step {
        let image: CGImage
        let point: CGPoint?
        let scale: CGFloat
    }

    private let queue = DispatchQueue(label: "x-shot.steps")
    /// The area in CG global points (origin top-left of the primary screen), for testing clicks.
    private let globalRect: CGRect
    private let scale: CGFloat
    private let onStep: @Sendable (Step) -> Void
    private let onInterrupted: @Sendable () -> Void
    private var stream: SCStream?
    private var monitor: Any?
    /// The last few complete frames, oldest first, with the time they were shown (seconds of uptime, the clock
    /// NSEvent.timestamp uses). Only touched on `queue`. Kept small: the buffers belong to the stream's pool.
    private var frames: [(pixels: CVPixelBuffer, time: TimeInterval)] = []
    private static let keptFrames = 5
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private static let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1e9
    }()

    private init(globalRect: CGRect, scale: CGFloat, onStep: @escaping @Sendable (Step) -> Void,
                 onInterrupted: @escaping @Sendable () -> Void) {
        self.globalRect = globalRect
        self.scale = scale
        self.onStep = onStep
        self.onInterrupted = onInterrupted
        super.init()
    }

    /// Starts watching `area` (points, top-left origin) of a display; `globalRect` is the same area in CG global
    /// coordinates and `scale` its pixels per point. `onStep` and `onInterrupted` run on the main queue.
    static func start(display displayID: CGDirectDisplayID, area: CGRect, globalRect: CGRect, scale: CGFloat,
                      onStep: @escaping @Sendable (Step) -> Void,
                      onInterrupted: @escaping @Sendable () -> Void) async throws -> StepRecorder {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenRecorder.Failure.displayGone
        }
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])

        let config = SCStreamConfiguration()
        config.sourceRect = area
        config.width = max(1, Int((area.width * scale).rounded()))
        config.height = max(1, Int((area.height * scale).rounded()))
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = false // the marker shows where the click went
        config.queueDepth = 8

        let recorder = StepRecorder(globalRect: globalRect, scale: scale, onStep: onStep, onInterrupted: onInterrupted)
        let stream = SCStream(filter: filter, configuration: config, delegate: recorder)
        try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: recorder.queue)
        try await stream.startCapture()
        recorder.stream = stream
        await MainActor.run {
            recorder.monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
                recorder.clicked(event)
            }
        }
        return recorder
    }

    /// Stops watching. Steps from clicks just before are still delivered (on the main queue) before this returns.
    /// Returns the area as it is now: what was typed after the last click is only in this picture.
    func stop() async -> Step? {
        await MainActor.run {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        try? await Task.sleep(for: .milliseconds(80)) // a click's frame is picked 40 ms after it
        try? await stream?.stopCapture()
        stream = nil
        return await withCheckedContinuation { (done: CheckedContinuation<Step?, Never>) in
            queue.async { [self] in
                let last = frames.last.flatMap { cgImage($0.pixels) }.map { Step(image: $0, point: nil, scale: scale) }
                frames.removeAll()
                DispatchQueue.main.async { done.resume(returning: last) } // after the steps the queue handed to main
            }
        }
    }

    /// On the main queue (global monitor). Clicks outside the area and the second click of a double-click don't
    /// count; clicks on x-shot's own windows (the stop badge) never get here.
    private func clicked(_ event: NSEvent) {
        guard event.clickCount <= 1 else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let p = CGPoint(x: event.locationInWindow.x, y: primaryHeight - event.locationInWindow.y)
        guard globalRect.contains(p) else { return }
        let point = CGPoint(x: (p.x - globalRect.minX) * scale, y: (p.y - globalRect.minY) * scale)
        let time = event.timestamp
        // The frame shown just before the click may still be on its way: pick 40 ms later.
        queue.asyncAfter(deadline: .now() + 0.04) { [self] in
            guard let frame = frames.last(where: { $0.time <= time }) ?? frames.first,
                  let image = cgImage(frame.pixels) else { return }
            let step = Step(image: image, point: point, scale: scale)
            DispatchQueue.main.async { self.onStep(step) }
        }
    }

    private func cgImage(_ pixels: CVPixelBuffer) -> CGImage? {
        let image = CIImage(cvPixelBuffer: pixels)
        return ci.createCGImage(image, from: image.extent, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    // MARK: SCStreamOutput / SCStreamDelegate (on `queue`)

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let shown = (info[.displayTime] as? UInt64).map { Double($0) * Self.secondsPerTick }
            ?? ProcessInfo.processInfo.systemUptime
        frames.append((pixels, shown))
        if frames.count > Self.keptFrames { frames.removeFirst(frames.count - Self.keptFrames) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("x-shot: steps stopped: \(error)")
        DispatchQueue.main.async { self.onInterrupted() }
    }
}

/// The pictures of one steps run: `01.png`, `02.png`, … in one folder, each with a thin dashed ring around the
/// click in the last used colour, and its number. Watermark and HEIC follow the settings, as for screenshots.
@MainActor
final class StepsSession {
    private(set) var folder: URL
    /// The saved pictures, in order. Complete once `finish()` has returned.
    private(set) var files: [URL] = []
    /// Per step: writing the picture, and its own text for Spotlight (the run may wander far from the screen it
    /// started on). Both run off the main thread, so the next click isn't handled late and gets its own frame.
    private var steps: [(save: Task<URL?, Never>, text: Task<[String], Never>)] = []
    var onCount: ((Int) -> Void)?

    init(folder: URL) { self.folder = folder }

    func add(_ step: StepRecorder.Step) {
        let n = steps.count + 1
        let url = folder.appendingPathComponent(String(format: "%02d", n))
            .appendingPathExtension(Settings.saveHEIC ? "heic" : "png")
        let look = Look.current, detect = Settings.detectContext
        let save = Task.detached(priority: .userInitiated) { () -> URL? in
            guard let data = Self.picture(n, step: step, look: look),
                  (try? data.write(to: url, options: .atomic)) != nil else { return nil }
            return url
        }
        let text = Task.detached(priority: .utility) {
            detect ? await TextRecognizer.recognize(step.image).map(\.text) : []
        }
        steps.append((save, text))
        if step.point != nil { onCount?(n) }
    }

    var isEmpty: Bool { steps.isEmpty }

    /// Waits until every picture is written; returns the recognized text of each, in the order of `files`.
    func finish() async -> [[String]] {
        var files: [URL] = [], texts: [[String]] = []
        for s in steps {
            guard let url = await s.save.value else { continue }
            files.append(url)
            texts.append(await s.text.value)
        }
        self.files = files
        return texts
    }

    /// Renames the folder (once the context is known) and keeps the file list in step.
    func moveFolder(to base: String) {
        let moved = Output.move(folder, to: base)
        guard moved != folder else { return }
        files = files.map { moved.appendingPathComponent($0.lastPathComponent) }
        folder = moved
    }

    /// The click as a thin dashed ring in the user's colour, and the step number as a small black disc with a white
    /// edge at its lower right, where the pointer would be (it's not in the picture). Thin, so the text under the
    /// click stays readable; a dark seam keeps the dashes visible on light screens. Two shapes and two colours, so
    /// click and step don't read as one thing. Near the right or bottom edge the number moves inside. Drawn into
    /// the picture: steps are never edited.
    /// The settings a picture is drawn with, read on the main thread when the click comes in.
    struct Look: @unchecked Sendable {
        let color: NSColor
        let watermark: String?
        let heic: Bool

        @MainActor static var current: Look {
            let mark = Settings.watermarkEnabled ? Settings.watermarkText : ""
            return Look(color: Settings.strokeColor, watermark: mark.isEmpty ? nil : mark, heic: Settings.saveHEIC)
        }
    }

    /// The file data of one step: marker (if it has a click), watermark, PNG or HEIC.
    nonisolated static func picture(_ n: Int, step: StepRecorder.Step, look: Look) -> Data? {
        let stamped = step.point.flatMap { stamp(n, on: step.image, at: $0, scale: step.scale, color: look.color) }
        guard let out = Renderer.export(image: stamped ?? step.image, scale: step.scale, annotations: [],
                                        watermark: look.watermark) else { return nil }
        return Output.encode(out, scale: step.scale, heic: look.heic)
    }

    nonisolated static func stamp(_ n: Int, on image: CGImage, at p: CGPoint, scale: CGFloat,
                                  color: NSColor) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.current = previous }

        let line = 2 * scale
        let ring = 24 * scale
        let r = 10 * scale
        let d = (ring + r * 1.1) * 0.7071
        var c = CGPoint(x: p.x + d, y: p.y + d)
        if c.x + r > CGFloat(w) { c.x = p.x - d }
        if c.y + r > CGFloat(h) { c.y = p.y - d }

        func withShadow(_ body: () -> Void) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1.5 * scale), blur: 4 * scale,
                          color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            body()
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        let path = NSBezierPath(ovalIn: CGRect(x: p.x - ring, y: p.y - ring, width: 2 * ring, height: 2 * ring))
        path.lineCapStyle = .round
        path.setLineDash([line * 4.5, line * 2.5], count: 2, phase: 0)
        path.lineWidth = line + 2 * scale // the seam: 1 pt on each side
        NSColor.black.withAlphaComponent(0.7).setStroke()
        path.stroke()
        path.lineWidth = line
        color.setStroke()
        path.stroke()
        withShadow {
            let disc = NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            NSColor(white: 0.08, alpha: 1).setFill()
            disc.fill()
            disc.lineWidth = 1.2 * scale
            NSColor.white.setStroke()
            disc.stroke()
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: r * 1.2, weight: .bold),
                                                    .foregroundColor: NSColor.white]
        let label = "\(n)" as NSString
        let labelSize = label.size(withAttributes: attrs)
        label.draw(at: CGPoint(x: c.x - labelSize.width / 2, y: c.y - labelSize.height / 2), withAttributes: attrs)
        return ctx.makeImage()
    }
}
