import AppKit
import ScreenCaptureKit

Settings.registerDefaults()

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--render-test"), i + 1 < args.count {
    // Dev check: renders every annotation type onto a synthetic image.
    exit(RenderTest.run(output: args[i + 1]) ? 0 : 1)
}

if let i = args.firstIndex(of: "--steps-test"), i + 2 < args.count {
    // Dev check: stamps step markers onto an image (centre, then near the lower right corner).
    let exitCode: Int32 = MainActor.assumeIsolated {
        guard let doc = ShotDocument.load(url: URL(fileURLWithPath: args[i + 1])) else { return 1 }
        let w = CGFloat(doc.image.width), h = CGFloat(doc.image.height)
        var image: CGImage? = doc.image
        for (n, p) in [(1, CGPoint(x: w / 2, y: h / 2)), (12, CGPoint(x: w - 20, y: h - 20))] {
            image = image.flatMap { StepsSession.stamp(n, on: $0, at: p, scale: doc.scale) }
        }
        guard let out = image else { return 1 }
        return Output.save(ShotDocument(image: out, scale: doc.scale, baseName: "steps-test"),
                           to: URL(fileURLWithPath: args[i + 2])) ? 0 : 1
    }
    exit(exitCode)
}

if let i = args.firstIndex(of: "--name-test"), i + 1 < args.count {
    // Dev check: runs text recognition + naming on image files (no window/URL context).
    let sema = DispatchSemaphore(value: 0)
    Task.detached {
        for path in args[(i + 1)...] {
            guard let doc = ShotDocument.load(url: URL(fileURLWithPath: path)) else { print("? \(path)"); continue }
            let start = Date()
            let c = await ContextDetector.enrich(ShotContext(appName: "Google Chrome"), image: doc.image)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            print("\((path as NSString).lastPathComponent)  [\(c.ocrLines.count) lines, \(ms) ms]")
            print("  headline: \(c.headline ?? "-")")
            print("  ai:       \(c.aiTopic ?? "-")")
            print("  name:     \(Naming.baseName(date: Date(), context: c))")
        }
        let t = ShotContext(appName: "Google Chrome", windowTitle: "Fix login redirect · Pull Request #123 · acme/web",
                            url: URL(string: "https://www.github.com/acme/web/pull/123"))
        print("title test: \(Naming.baseName(date: Date(), context: t))")
        print("ai status:  \(AINaming.status)")
        sema.signal()
    }
    sema.wait()
    exit(0)
}

if let i = args.firstIndex(of: "--window-test"), i + 1 < args.count {
    // Dev check: captures the frontmost window on its own (needs the screen-recording permission).
    let sema = DispatchSemaphore(value: 0)
    Task.detached {
        if let w = WindowList.snapshot().first(where: { $0.bounds.width > 200 && $0.bounds.height > 200 }) {
            do {
                if let shot = try await CaptureController.snapshotWindow(w),
                   let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[i + 1]) as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, shot.image, nil)
                    CGImageDestinationFinalize(dest)
                    print("\(w.owner): window \(w.bounds.size) pt -> image \(shot.image.width)x\(shot.image.height) px @\(shot.scale)x, alpha \(shot.image.alphaInfo.rawValue)")
                } else { print("window not found by ScreenCaptureKit") }
            } catch { print("capture failed: \(error)") }
        } else { print("no window") }
        sema.signal()
    }
    sema.wait()
    exit(0)
}

if let i = args.firstIndex(of: "--record-test"), i + 1 < args.count {
    // Dev check: records a 641 × 401 area of the main display for 3 s with the red frame up, like the app does
    // (expect a 640 × 400 MP4, and x-shot listed so its own windows are excluded). Needs the screen-recording permission.
    _ = NSApplication.shared
    let frame = MainActor.assumeIsolated { RecordingFrame(globalRect: CGRect(x: 100, y: 100, width: 641, height: 401)) {} }
    let sema = DispatchSemaphore(value: 0)
    Task.detached {
        do {
            let recorder = try await ScreenRecorder.start(display: CGMainDisplayID(), area: CGRect(x: 100.4, y: 100, width: 641, height: 401),
                                                          to: URL(fileURLWithPath: args[i + 1])) { print("interrupted") }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            print("x-shot listed (excludable) with frame up: \(content.applications.contains { $0.processID == getpid() })")
            try await Task.sleep(for: .seconds(3))
            print("finished: \(await recorder.stop())")
        } catch { print("record failed: \(error)") }
        sema.signal()
    }
    while sema.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    _ = frame
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
