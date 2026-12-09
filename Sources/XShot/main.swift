import AppKit

Settings.registerDefaults()

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--render-test"), i + 1 < args.count {
    // Dev check: renders every annotation type onto a synthetic image.
    exit(RenderTest.run(output: args[i + 1]) ? 0 : 1)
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

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
