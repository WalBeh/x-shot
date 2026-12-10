import AppKit
import Vision

// Context detection for file names:
//   1. the window under the selection (title, app)
//   2. the active browser tab's URL (AppleScript, optional)
//   3. on-device text recognition (Vision) for a headline + Spotlight metadata

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let owner: String
    let title: String
    /// Global CoreGraphics coordinates (top-left origin).
    let bounds: CGRect
}

struct RecognizedLine {
    let text: String
    /// Normalized Vision box (origin bottom-left, 0...1).
    let box: CGRect
}

struct ShotContext {
    var appName: String?
    var bundleID: String?
    var windowTitle: String?
    var url: URL?
    var ocrLines: [String] = []
    var headline: String?
    /// Stage 4: on-device model summary (macOS 26+ with Apple Intelligence).
    var aiTopic: String?
}

// MARK: - 1. Window under the selection

enum WindowList {
    /// On-screen app windows, front to back, without x-shot's own.
    static func snapshot() -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { d in
            guard (d[kCGWindowLayer as String] as? Int) == 0,
                  let id = d[kCGWindowNumber as String] as? CGWindowID,
                  let pid = d[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  (d[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let boundsDict = d[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { return nil }
            return WindowInfo(id: id, pid: pid,
                              owner: d[kCGWindowOwnerName as String] as? String ?? "",
                              title: d[kCGWindowName as String] as? String ?? "",
                              bounds: bounds)
        }
    }

    /// Topmost window containing the selection's centre, else the one overlapping it most.
    static func window(under rect: CGRect, in windows: [WindowInfo]) -> WindowInfo? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if let hit = windows.first(where: { $0.bounds.contains(center) }) { return hit }
        func area(_ w: WindowInfo) -> CGFloat {
            let i = w.bounds.intersection(rect)
            return i.isNull ? 0 : i.width * i.height
        }
        return windows.filter { area($0) > 0 }.max { area($0) < area($1) }
    }
}

enum ContextDetector {
    static func initial(window: WindowInfo?, frontApp: NSRunningApplication?) -> ShotContext {
        var c = ShotContext()
        if let window {
            let app = NSRunningApplication(processIdentifier: window.pid)
            c.appName = app?.localizedName ?? window.owner
            c.bundleID = app?.bundleIdentifier
            c.windowTitle = window.title.isEmpty ? nil : window.title
        } else if let frontApp, frontApp.bundleIdentifier != Bundle.main.bundleIdentifier {
            c.appName = frontApp.localizedName
            c.bundleID = frontApp.bundleIdentifier
        }
        return c
    }

    /// Adds browser URL and recognized text. Runs off the main thread where it matters.
    static func enrich(_ context: ShotContext, image: CGImage) async -> ShotContext {
        var c = context
        guard Settings.detectContext else { return c }
        async let lines = TextRecognizer.recognize(image)
        if Settings.readBrowserURL, let bundleID = c.bundleID {
            c.url = await BrowserURL.fetch(bundleID: bundleID, windowTitle: c.windowTitle)
        }
        let recognized = await lines
        c.ocrLines = recognized.map(\.text)
        c.headline = Naming.headline(recognized)
        if Settings.aiNaming { c.aiTopic = await AINaming.topic(for: c) }
        return c
    }
}

// MARK: - 2. Browser URL

enum BrowserURL {
    private static let chromium: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "org.chromium.Chromium",
        "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi", "company.thebrowser.Browser",
    ]
    private static let safari: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]

    static func isBrowser(_ bundleID: String) -> Bool { chromium.contains(bundleID) || safari.contains(bundleID) }

    /// URL of the front tab, if it belongs to the captured window (titles must match).
    static func fetch(bundleID: String, windowTitle: String?) async -> URL? {
        let script: String
        if chromium.contains(bundleID) {
            script = """
            tell application id "\(bundleID)" to return (URL of active tab of front window) & linefeed & (title of active tab of front window)
            """
        } else if safari.contains(bundleID) {
            script = """
            tell application id "\(bundleID)" to return (URL of front document) & linefeed & (name of front document)
            """
        } else {
            return nil
        }
        guard let out = await osascript(script) else { return nil }
        let parts = out.components(separatedBy: "\n")
        guard let urlString = parts.first, let url = URL(string: urlString), url.scheme?.hasPrefix("http") == true else { return nil }
        let tabTitle = parts.dropFirst().joined(separator: "\n")
        if let windowTitle, !windowTitle.isEmpty, !tabTitle.isEmpty, !windowTitle.contains(tabTitle) { return nil }
        return url
    }

    /// Runs osascript as a child process: thread-safe, attributed to x-shot for the Automation prompt.
    private static func osascript(_ source: String, timeout: TimeInterval = 15) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                continuation.resume(returning: nil)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
            // Read while it runs: a full pipe (huge output) would otherwise block osascript until the timeout.
            DispatchQueue.global(qos: .userInitiated).async {
                let data = out.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: process.terminationStatus == 0 ? text : nil)
            }
        }
    }
}

// MARK: - 3. Text recognition (Vision, on-device)

enum TextRecognizer {
    static func recognize(_ image: CGImage) async -> [RecognizedLine] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = ["de-DE", "en-US"]
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                try? handler.perform([request])
                let lines: [RecognizedLine] = (request.results ?? []).compactMap { observation in
                    guard let best = observation.topCandidates(1).first, best.confidence >= 0.3 else { return nil }
                    return RecognizedLine(text: best.string, box: observation.boundingBox)
                }
                continuation.resume(returning: lines)
            }
        }
    }
}

// MARK: - Naming

enum Naming {
    /// 2026-12-09_14-32-05_Chrome_github.com_fix-login-redirect
    static func baseName(date: Date, context: ShotContext?) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        var parts = [f.string(from: date)]
        guard let c = context else { return parts[0] }

        let app = c.appName.map(shortAppName).map(appSlug) ?? ""
        if !app.isEmpty { parts.append(app) }
        if Settings.detectContext {
            if let host = c.url?.host {
                parts.append(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
            }
            if let topic = topic(c), topic != app.lowercased() { parts.append(topic) }
        }
        return parts.joined(separator: "_")
    }

    static func topic(_ c: ShotContext) -> String? {
        if let ai = c.aiTopic {
            let slug = slugify(ai)
            if !slug.isEmpty { return slug }
        }
        if let title = c.windowTitle.map(cleanTitle), isMeaningful(title, app: c.appName) {
            let slug = slugify(title)
            if !slug.isEmpty { return slug }
        }
        if let headline = c.headline {
            let slug = slugify(headline)
            if !slug.isEmpty { return slug }
        }
        return nil
    }

    /// The most prominent line: large text, preferably near the top.
    static func headline(_ lines: [RecognizedLine]) -> String? {
        func score(_ l: RecognizedLine) -> CGFloat { l.box.height * (0.75 + 0.25 * l.box.maxY) }
        let candidates = lines.filter { l in
            let t = l.text.trimmingCharacters(in: .whitespaces)
            let letters = t.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
            return letters >= 4 && Double(letters) / Double(max(t.count, 1)) > 0.5 && t.count <= 90
        }
        return candidates.max { score($0) < score($1) }?.text
    }

    /// "Fix login · Pull Request #123 · org/repo" -> "Fix login"
    static func cleanTitle(_ title: String) -> String {
        var t = title
        for suffix in [" - Google Chrome", " — Mozilla Firefox", " - Mozilla Firefox", " - Microsoft Edge", " - Brave"] {
            if t.hasSuffix(suffix) { t = String(t.dropLast(suffix.count)) }
        }
        for separator in [" · ", " — ", " – ", " - ", " | "] {
            let parts = t.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count > 1, let first = parts.first(where: { $0.count >= 3 }) {
                t = first
                break
            }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let generic: Set<String> = [
        "new tab", "neuer tab", "untitled", "unbenannt", "start page", "startseite", "home", "window", "fenster",
    ]

    static func isMeaningful(_ title: String, app: String?) -> Bool {
        let t = title.lowercased()
        guard t.count >= 3, !generic.contains(t) else { return false }
        if let app, t == app.lowercased() || t == shortAppName(app).lowercased() { return false }
        return true
    }

    static func shortAppName(_ name: String) -> String {
        let map = [
            "Google Chrome": "Chrome", "Google Chrome Canary": "Chrome", "Microsoft Edge": "Edge",
            "Brave Browser": "Brave", "Visual Studio Code": "VSCode", "Code": "VSCode",
            "Microsoft Outlook": "Outlook", "Microsoft Teams": "Teams", "Microsoft Word": "Word",
            "Microsoft Excel": "Excel", "Microsoft PowerPoint": "PowerPoint",
        ]
        return map[name] ?? name
    }

    /// Keeps the app name's capitalisation: "Google Chrome" -> "Chrome", "System Settings" -> "System-Settings".
    static func appSlug(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        let cleaned = transliterate(s).replacingOccurrences(of: " ", with: "-").unicodeScalars.filter { allowed.contains($0) }
        return String(String.UnicodeScalarView(cleaned).prefix(30))
    }

    /// "Fehler beim Login (500)!" -> "fehler-beim-login-500"; at most 6 words / 50 chars.
    static func slugify(_ s: String) -> String {
        let lower = transliterate(s.lowercased())
        let words = lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        var out: [String] = []
        var length = 0
        for w in words.prefix(6) {
            if length + w.count + (out.isEmpty ? 0 : 1) > 50 { break }
            out.append(w)
            length += w.count + 1
        }
        return out.joined(separator: "-")
    }

    private static func transliterate(_ s: String) -> String {
        var t = s
        for (a, b) in ["ä": "ae", "ö": "oe", "ü": "ue", "Ä": "Ae", "Ö": "Oe", "Ü": "Ue", "ß": "ss"] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

// MARK: - Spotlight metadata

enum FileMetadata {
    /// Stores URL, window title and recognized text as Spotlight-indexed extended attributes.
    /// Nothing when context detection is off; no recognized text once something is pixelated.
    @MainActor
    static func apply(_ doc: ShotDocument, to url: URL) { apply(doc.effectiveContext, to: url) }

    static func apply(_ context: ShotContext?, to url: URL) {
        guard Settings.detectContext, let c = context else { return }
        var comment: [String] = []
        if let u = c.url { comment.append(u.absoluteString) }
        if let t = c.windowTitle, !t.isEmpty { comment.append(t) }
        if !c.ocrLines.isEmpty { comment.append(c.ocrLines.joined(separator: "\n")) }
        if !comment.isEmpty { set("kMDItemFinderComment", String(comment.joined(separator: "\n\n").prefix(8000)), on: url) }
        if let u = c.url { set("kMDItemWhereFroms", [u.absoluteString], on: url) }
    }

    private static func set(_ key: String, _ value: Any, on url: URL) {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) else { return }
        _ = data.withUnsafeBytes { buffer in
            setxattr(url.path, "com.apple.metadata:\(key)", buffer.baseAddress, buffer.count, 0, 0)
        }
    }
}
