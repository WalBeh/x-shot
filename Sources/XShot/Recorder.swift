import AVFoundation
import ScreenCaptureKit
import VideoToolbox

/// Records an area of a display to an MP4: silent, H.264, 30 fps, at point resolution (1x keeps files small and
/// sharp enough for chats). The cursor is shown; clicks get a ring on macOS 15+. x-shot's own windows are left out.
///
/// Everything touching the writer runs on `queue`, where ScreenCaptureKit also delivers frames.
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    enum Failure: LocalizedError {
        case displayGone
        var errorDescription: String? {
            L("The screen to record is no longer available.", "Der Bildschirm ist nicht mehr verfügbar.")
        }
    }

    let url: URL

    private let queue = DispatchQueue(label: "x-shot.recorder")
    private let onInterrupted: @Sendable () -> Void
    private var stream: SCStream?
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private var sessionStarted = false
    private var lastFrame = CMTime.invalid

    private init(url: URL, size: CGSize, onInterrupted: @escaping @Sendable () -> Void) throws {
        self.url = url
        self.onInterrupted = onInterrupted
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let (w, h) = (Int(size.width), Int(size.height))
        input = AVAssetWriterInput(mediaType: .video, outputSettings: Self.videoSettings(width: w, height: h))
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        super.init()
    }

    /// H.264 tuned for screens, which mostly stand still: constant quality instead of a fixed bitrate, and a full
    /// keyframe only every 30 s. About 5× smaller than a fixed bitrate with keyframes every 2 s, as sharp as
    /// ffmpeg's x264 at CRF 28. Encoders without a quality mode (older Macs) get the bitrate instead.
    static func videoSettings(width w: Int, height h: Int) -> [String: Any] {
        var properties: [String: Any] = [
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoExpectedSourceFrameRateKey: 30,
            AVVideoMaxKeyFrameIntervalDurationKey: 30,
            AVVideoMaxKeyFrameIntervalKey: 900,
        ]
        var supported: CFDictionary?
        var encoderID: CFString?
        if VTCopySupportedPropertyDictionaryForEncoder(width: Int32(w), height: Int32(h), codecType: kCMVideoCodecType_H264,
                                                       encoderSpecification: nil, encoderIDOut: &encoderID,
                                                       supportedPropertiesOut: &supported) == noErr,
           (supported as? [String: Any])?[kVTCompressionPropertyKey_Quality as String] != nil {
            properties[AVVideoQualityKey] = 0.7
        } else {
            properties[AVVideoAverageBitRateKey] = max(2_000_000, w * h * 4)
        }
        return [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                AVVideoCompressionPropertiesKey: properties]
    }

    /// Starts recording `area` (points, top-left origin) of a display into `url`. `onInterrupted` runs on the main
    /// queue if the stream stops by itself (display unplugged, …). No file is left behind if starting fails.
    static func start(display displayID: CGDirectDisplayID, area: CGRect, to url: URL,
                      onInterrupted: @escaping @Sendable () -> Void) async throws -> ScreenRecorder {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw Failure.displayGone }
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])

        // H.264: even dimensions, at most 4K. At 1:1, snap the source to whole points so nothing gets resampled.
        let fit = min(1, 3840 / max(area.width, 1), 2160 / max(area.height, 1))
        let size = CGSize(width: max(2, (area.width * fit / 2).rounded(.down) * 2),
                          height: max(2, (area.height * fit / 2).rounded(.down) * 2))
        let config = SCStreamConfiguration()
        config.sourceRect = fit < 1 ? area
            : CGRect(x: area.minX.rounded(), y: area.minY.rounded(), width: size.width, height: size.height)
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = true
        config.queueDepth = 6
        if #available(macOS 15.0, *) { config.showMouseClicks = true }

        let recorder = try ScreenRecorder(url: url, size: size, onInterrupted: onInterrupted)
        let stream = SCStream(filter: filter, configuration: config, delegate: recorder)
        do {
            try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: recorder.queue)
            try await stream.startCapture()
        } catch {
            try? FileManager.default.removeItem(at: url) // AVAssetWriter may have created it already
            throw error
        }
        recorder.stream = stream
        // Open the file only now that frames flow; earlier frames are skipped by the status check.
        let started = await withCheckedContinuation { continuation in
            recorder.queue.async { continuation.resume(returning: recorder.writer.startWriting()) }
        }
        guard started else {
            _ = await recorder.stop()
            throw recorder.writer.error ?? Failure.displayGone
        }
        return recorder
    }

    /// Stops and finishes the file. Returns false (and removes the file) if nothing usable was recorded.
    func stop() async -> Bool {
        try? await stream?.stopCapture()
        stream = nil
        let ok = await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard lastFrame.isValid, writer.status == .writing else {
                    if writer.status == .writing { writer.cancelWriting() }
                    continuation.resume(returning: false)
                    return
                }
                // Frames only arrive when something changes: hold the last one until the moment of stopping.
                let now = CMClockGetTime(CMClockGetHostTimeClock())
                input.markAsFinished()
                writer.endSession(atSourceTime: CMTimeMaximum(now, lastFrame))
                writer.finishWriting { [self] in
                    continuation.resume(returning: writer.status == .completed)
                }
            }
        }
        if !ok { try? FileManager.default.removeItem(at: url) }
        return ok
    }

    // MARK: SCStreamOutput / SCStreamDelegate (on `queue`)

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              writer.status == .writing else { return }
        let time = buffer.presentationTimeStamp
        if !sessionStarted {
            writer.startSession(atSourceTime: time)
            sessionStarted = true
        }
        if input.isReadyForMoreMediaData, input.append(buffer) { lastFrame = time }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("x-shot: recording stopped: \(error)")
        DispatchQueue.main.async { self.onInterrupted() }
    }
}
