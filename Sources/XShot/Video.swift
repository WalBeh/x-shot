import AppKit
import AVKit

/// Red frame around the area being recorded, with a small badge (running time or number of steps, "⌃6 to stop",
/// click stops).
/// The badge matters: on a full menu bar (notch) the menu-bar icon is often hidden. Neither is in the video
/// (the recorder excludes x-shot's own windows); the frame is click-through.
final class RecordingFrame: NSWindow {
    private let badge: RecordingBadge

    init(globalRect r: CGRect, onStop: @escaping () -> Void) {
        // CG global (top-left origin) -> AppKit (bottom-left origin of the primary screen).
        let primaryHeight = NSScreen.screens.first?.frame.height ?? r.maxY
        let area = NSRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        badge = RecordingBadge(below: area, onStop: onStop)
        super.init(contentRect: area.insetBy(dx: -4, dy: -4), styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        canHide = false // stays while x-shot hides itself to hand the focus back
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        contentView = FrameView()
        orderFrontRegardless()
        badge.orderFrontRegardless()
    }

    func update(seconds s: Int) { badge.update(String(format: "● %d:%02d", s / 60, s % 60)) }
    func update(steps n: Int) { badge.update("● " + (n == 1 ? L("1 step", "1 Schritt") : L("\(n) steps", "\(n) Schritte"))) }

    override func orderOut(_ sender: Any?) {
        badge.orderOut(sender)
        super.orderOut(sender)
    }

    private final class FrameView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 4, yRadius: 4)
            path.lineWidth = 3
            NSColor.systemRed.withAlphaComponent(0.9).setStroke()
            path.stroke()
        }
    }
}

/// "● 0:12 · ⌃6 to stop" under the bottom-right corner of the area (inside it if there is no room, e.g. full
/// screen). A click stops; it never takes the focus from the app being recorded.
private final class RecordingBadge: NSPanel {
    private let label = NSTextField(labelWithString: "")
    private let onStop: () -> Void

    init(below area: NSRect, onStop: @escaping () -> Void) {
        self.onStop = onStop
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        canHide = false
        hidesOnDeactivate = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        label.textColor = .white
        let pill = NSView()
        pill.wantsLayer = true
        pill.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.92).cgColor
        pill.layer?.cornerRadius = 11
        pill.toolTip = L("Click to stop recording", "Klicken stoppt die Aufnahme")
        label.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
        contentView = pill
        update("● 0:00")

        // Below the area's bottom-right corner; pulled onto the screen (inside the area) when there is no room.
        let size = frame.size
        var origin = NSPoint(x: area.maxX - size.width, y: area.minY - size.height - 8)
        let screen = NSScreen.screens.first { $0.frame.intersects(area) }?.visibleFrame ?? area
        origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - size.width - 8)
        origin.y = min(max(origin.y, screen.minY + 8), screen.maxY - size.height - 8)
        setFrameOrigin(origin)
    }

    /// `status` is "● 0:12" or "● 3 steps"; the badge adds how to stop.
    func update(_ status: String) {
        label.stringValue = status + "  ·  " + L("⌃6 to stop", "⌃6 stoppt")
        let right = frame.maxX // grows to the left: it sits at the area's right edge ("9 steps" -> "10 steps")
        setContentSize(NSSize(width: ceil(label.intrinsicContentSize.width) + 20, height: 22))
        setFrameOrigin(NSPoint(x: right - frame.width, y: frame.minY))
    }

    override var canBecomeKey: Bool { false }
    override func mouseDown(with event: NSEvent) { onStop() }
}

/// After a recording (⌃6, V): preview with Apple's trim bar. "Trim" cuts the file in place,
/// "Cancel" keeps it as recorded. Either way the file is already saved and on the clipboard.
@MainActor
final class VideoTrimController: NSWindowController, NSWindowDelegate {
    let url: URL
    var onTrimmed: ((URL) -> Void)?
    var onClose: ((VideoTrimController) -> Void)?
    private let playerView = AVPlayerView()

    init(url: URL) {
        self.url = url
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = url.deletingPathExtension().lastPathComponent
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        super.init(window: window)
        window.delegate = self
        playerView.controlsStyle = .inline
        playerView.player = AVPlayer(url: url)
        window.contentView = playerView
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        Task {
            // Window sized to the video (1:1 if it fits), then straight into trimming.
            let asset = AVURLAsset(url: url)
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize), let window,
               let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
                let f = min(1, visible.width * 0.85 / size.width, (visible.height * 0.85 - 80) / size.height)
                window.setContentSize(NSSize(width: max(480, size.width * f), height: max(270, size.height * f + 80)))
            }
            window?.center()
            showWindow(nil)
            window?.makeKeyAndOrderFront(nil)
            window?.orderFrontRegardless() // even if macOS doesn't grant the activation (hotkey from the background)
            // The player needs a moment (~0.3 s) before it can trim; asking once right away just shows a player.
            for _ in 0..<100 where !playerView.canBeginTrimming && playerView.player?.currentItem?.status != .failed {
                try? await Task.sleep(for: .milliseconds(50))
            }
            if playerView.canBeginTrimming {
                trimmingEnded(await playerView.beginTrimming())
            }
        }
    }

    private func trimmingEnded(_ result: AVPlayerViewTrimResult) {
        guard result == .okButton, let item = playerView.player?.currentItem else { close(); return }
        let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : .zero
        let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : item.duration
        guard start > .zero || end < item.duration else { close(); return } // nothing cut
        playerView.player = nil // let go of the file before replacing it
        Task {
            if await Self.trim(url, to: CMTimeRange(start: start, end: end)) {
                onTrimmed?(url)
                Feedback.shutter()
            } else {
                NSSound.beep()
            }
            close()
        }
    }

    /// Re-encodes the range (frame-exact, unlike a pass-through cut at keyframes) with the recorder's settings,
    /// so a trimmed video stays as small as the recording, and replaces the file.
    private static func trim(_ url: URL, to range: CMTimeRange) async -> Bool {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".x-shot-trim-\(UUID().uuidString).mp4")
        do {
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let size = try await track.load(.naturalSize)
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = range
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ])
            output.alwaysCopiesSampleData = false
            reader.add(output)
            let writer = try AVAssetWriter(outputURL: tmp, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings:
                ScreenRecorder.videoSettings(width: Int(size.width), height: Int(size.height)))
            writer.add(input)
            guard reader.startReading(), writer.startWriting() else {
                throw reader.error ?? writer.error ?? CocoaError(.fileWriteUnknown)
            }
            writer.startSession(atSourceTime: range.start)
            let pump = TrimPump(output: output, input: input)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                pump.run { done.resume() }
            }
            writer.endSession(atSourceTime: range.end)
            await writer.finishWriting()
            guard reader.status == .completed, writer.status == .completed else {
                reader.cancelReading()
                throw writer.error ?? reader.error ?? CocoaError(.fileWriteUnknown)
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
            return true
        } catch {
            NSLog("x-shot: trim failed: \(error)")
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        playerView.player?.pause()
        playerView.player = nil // releases the file, and ends a trim that is still open
        onClose?(self)
    }
}

/// Feeds decoded frames from the reader to the writer on its own queue until the range is done.
private final class TrimPump: @unchecked Sendable {
    private let output: AVAssetReaderTrackOutput
    private let input: AVAssetWriterInput
    private let queue = DispatchQueue(label: "x-shot.trim")

    init(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput) {
        self.output = output
        self.input = input
    }

    func run(finished: @escaping @Sendable () -> Void) {
        input.requestMediaDataWhenReady(on: queue) { [self] in
            while input.isReadyForMoreMediaData {
                guard let sample = output.copyNextSampleBuffer(), input.append(sample) else {
                    input.markAsFinished()
                    finished()
                    return
                }
            }
        }
    }
}
