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
    /// A click and the area just before it. `point` is in image pixels, origin top-left.
    struct Step {
        let image: CGImage
        let point: CGPoint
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
    func stop() async {
        await MainActor.run {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        try? await Task.sleep(for: .milliseconds(80)) // a click's frame is picked 40 ms after it
        try? await stream?.stopCapture()
        stream = nil
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                frames.removeAll()
                DispatchQueue.main.async { done.resume() } // after the steps the queue handed to main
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

/// The pictures of one steps run: `01.png`, `02.png`, … in one folder, each with a ring around the click and its
/// number, in the last used colour and stroke width. Watermark and HEIC follow the settings, as for screenshots.
@MainActor
final class StepsSession {
    private(set) var folder: URL
    private(set) var files: [URL] = []
    /// Each picture's own text, for Spotlight: the run may wander far from the screen it started on.
    private var texts: [Task<[String], Never>] = []
    var onCount: ((Int) -> Void)?

    init(folder: URL) { self.folder = folder }

    func add(_ step: StepRecorder.Step) {
        let n = files.count + 1
        let name = String(format: "%02d", n)
        let doc = ShotDocument(image: step.image, scale: step.scale, baseName: name)
        doc.annotations = Self.marker(n, at: step.point, imageSize: CGSize(width: step.image.width, height: step.image.height),
                                      scale: step.scale)
        let url = folder.appendingPathComponent(name).appendingPathExtension(Settings.saveHEIC ? "heic" : "png")
        guard Output.save(doc, to: url) else { return }
        files.append(url)
        let image = step.image, detect = Settings.detectContext
        texts.append(Task.detached(priority: .utility) {
            detect ? await TextRecognizer.recognize(image).map(\.text) : []
        })
        onCount?(files.count)
    }

    /// The recognized text of each picture, in the order of `files`.
    func recognizedText() async -> [[String]] {
        var all: [[String]] = []
        for t in texts { all.append(await t.value) }
        return all
    }

    /// Renames the folder (once the context is known) and keeps the file list in step.
    func moveFolder(to base: String) {
        let moved = Output.move(folder, to: base)
        guard moved != folder else { return }
        files = files.map { moved.appendingPathComponent($0.lastPathComponent) }
        folder = moved
    }

    /// A ring around the click, so it can't be mistaken for an app's badge, and the number at its lower right,
    /// where the pointer would be (it's not in the picture). Near the right or bottom edge the number moves inside.
    static func marker(_ n: Int, at p: CGPoint, imageSize: CGSize, scale: CGFloat) -> [Annotation] {
        let color = Settings.strokeColor, size = Settings.strokeSize
        let ring = 18 * scale
        let r = Renderer.counterRadius(size: size, scale: scale)
        let d = (ring + r * 0.8) * 0.7071
        var c = CGPoint(x: p.x + d, y: p.y + d)
        if c.x + r > imageSize.width { c.x = p.x - d }
        if c.y + r > imageSize.height { c.y = p.y - d }
        return [
            Annotation(shape: .ellipse(CGRect(x: p.x - ring, y: p.y - ring, width: 2 * ring, height: 2 * ring)),
                       color: color, size: size),
            Annotation(shape: .counter(n, c), color: color, size: size),
        ]
    }
}
