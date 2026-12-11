import AppKit
import ImageIO

/// Clipboard and file output. The file is written right after the capture and then only overwritten
/// (editor Done) or renamed (once the context is known) — never left half-done.
@MainActor
enum Output {
    /// Copy to the clipboard and save to disk.
    static func deliver(_ doc: ShotDocument) {
        guard let png = render(doc) else { return }
        copy(png)
        write(png, doc)
    }

    /// Clipboard only.
    static func copy(_ doc: ShotDocument) {
        guard let png = render(doc) else { return }
        copy(png)
    }

    /// Moves an already saved file so it matches `doc.baseName`, and refreshes its Spotlight metadata.
    static func rename(_ doc: ShotDocument) {
        guard let old = doc.fileURL else { return }
        var url = old
        if !isNamed(old, doc.baseName) {
            do {
                url = try uniqueURL(for: doc.baseName, ext: old.pathExtension)
                try FileManager.default.moveItem(at: old, to: url)
                doc.fileURL = url
            } catch {
                report(error)
                url = old
            }
        }
        FileMetadata.apply(doc, to: url)
    }

    /// An exported picture as PNG or HEIC file data, without touching the clipboard. Safe off the main thread:
    /// steps encode there, so the next click isn't handled late.
    nonisolated static func encode(_ image: CGImage, scale: CGFloat, heic: Bool) -> Data? {
        if heic { return try? heicData(image, scale: scale) }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: Video and steps

    /// Videos and steps need files even with "save" off (the clipboard holds the files): then a temporary folder.
    static var videoFolder: URL {
        Settings.saveToDisk ? Settings.saveFolder
            : FileManager.default.temporaryDirectory.appendingPathComponent("x-shot", isDirectory: true)
    }

    /// Renames a finished recording (a video, or the folder of steps) to `base`; returns where it ended up.
    static func move(_ url: URL, to base: String) -> URL {
        // A folder has no extension, even if its name has a dot (`…_github.com_…`).
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        guard !isNamed(url, base, folder: isFolder) else { return url }
        do {
            let new = try uniqueURL(for: base, ext: isFolder ? "" : url.pathExtension, in: url.deletingLastPathComponent())
            try FileManager.default.moveItem(at: url, to: new)
            return new
        } catch {
            report(error)
            return url
        }
    }

    /// Puts a file (not its contents) on the clipboard: chats and Finder paste it as an attachment.
    static func copyFile(_ url: URL) { copyFiles([url]) }

    static func copyFiles(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls.map { $0 as NSURL })
    }

    // MARK: Internals

    private struct PNG {
        let data: Data
        let tiff: Data?
        let image: CGImage
        let scale: CGFloat
    }

    private static func render(_ doc: ShotDocument) -> PNG? {
        guard let image = Renderer.export(doc) else { NSSound.beep(); return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        // Point size from the exported image itself (it may include the backdrop): Retina stays at 144 dpi.
        rep.size = CGSize(width: CGFloat(image.width) / doc.scale, height: CGFloat(image.height) / doc.scale)
        guard let data = rep.representation(using: .png, properties: [:]) else { NSSound.beep(); return nil }
        return PNG(data: data, tiff: rep.tiffRepresentation, image: image, scale: doc.scale)
    }

    private static func copy(_ png: PNG) {
        let item = NSPasteboardItem()
        item.setData(png.data, forType: .png)
        if let tiff = png.tiff { item.setData(tiff, forType: .tiff) }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([item])
    }

    private static func write(_ png: PNG, _ doc: ShotDocument) {
        guard Settings.saveToDisk else { return }
        do {
            // An existing file keeps its format, even if the setting changed since.
            let url = try doc.fileURL ?? uniqueURL(for: doc.baseName, ext: Settings.saveHEIC ? "heic" : "png")
            let data = url.pathExtension == "heic" ? try heic(png) : png.data
            try data.write(to: url, options: .atomic) // atomic write drops xattrs -> re-applied by rename
            doc.fileURL = url
            rename(doc)
        } catch {
            report(error)
        }
    }

    /// HEIC at quality 0.9: about 4–5× smaller than PNG for screenshots, text stays crisp. Keeps transparency
    /// (window corners) and the Retina resolution (144 dpi).
    private static func heic(_ png: PNG) throws -> Data { try heicData(png.image, scale: png.scale) }

    private nonisolated static func heicData(_ image: CGImage, scale: CGFloat) throws -> Data {
        let data = NSMutableData()
        let dpi = 72 * scale
        guard let dest = CGImageDestinationCreateWithData(data, "public.heic" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, image, [
            kCGImageDestinationLossyCompressionQuality: 0.9,
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    /// `name.png` or a collision variant `name-2.png` counts as already named.
    private static func isNamed(_ url: URL, _ base: String, folder: Bool = false) -> Bool {
        let name = folder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        guard name.hasPrefix(base) else { return false }
        let rest = name.dropFirst(base.count)
        return rest.isEmpty || (rest.first == "-" && rest.dropFirst().allSatisfy(\.isNumber) && rest.count > 1)
    }

    /// A free name in `folder`; an empty `ext` gives a name for a folder.
    static func uniqueURL(for base: String, ext: String = "png", in folder: URL = Settings.saveFolder) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func named(_ name: String) -> URL {
            let url = folder.appendingPathComponent(name)
            return ext.isEmpty ? url : url.appendingPathExtension(ext)
        }
        var url = named(base)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = named("\(base)-\(n)")
            n += 1
        }
        return url
    }

    /// Saving must not fail silently: beep always, explain once per launch.
    private static var reported = false

    private static func report(_ error: Error) {
        NSLog("x-shot: save failed: \(error)")
        NSSound.beep()
        guard !reported else { return }
        reported = true
        Alerts.show(L("Screenshot could not be saved", "Screenshot konnte nicht gespeichert werden"),
                    L("It is on the clipboard. Check the save folder in Settings.\n\n", "Er ist in der Zwischenablage. Prüfe den Speicherordner in den Einstellungen.\n\n")
                        + error.localizedDescription)
    }
}
