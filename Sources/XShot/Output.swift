import AppKit

enum Output {
    /// Copy to the clipboard and save to disk.
    static func deliver(_ doc: ShotDocument) {
        guard let png = render(doc) else { return }
        copy(png)
        write(png, doc)
    }

    /// Clipboard only — instant, used right after the capture.
    static func copy(_ doc: ShotDocument) {
        guard let png = render(doc) else { return }
        copy(png)
    }

    /// Disk only. Repeated calls overwrite the same file.
    static func save(_ doc: ShotDocument) {
        guard Settings.saveToDisk, let png = render(doc) else { return }
        write(png, doc)
    }

    /// Moves an already saved file so it matches `doc.baseName`.
    static func rename(_ doc: ShotDocument) {
        guard let old = doc.fileURL, old.deletingPathExtension().lastPathComponent != doc.baseName else {
            if let url = doc.fileURL, let c = doc.context { FileMetadata.apply(c, to: url) }
            return
        }
        do {
            let new = try uniqueURL(for: doc.baseName)
            try FileManager.default.moveItem(at: old, to: new)
            doc.fileURL = new
            if let c = doc.context { FileMetadata.apply(c, to: new) }
        } catch {
            NSLog("x-shot: rename failed: \(error)")
        }
    }

    // MARK: Internals

    private struct PNG {
        let data: Data
        let tiff: Data?
    }

    private static func render(_ doc: ShotDocument) -> PNG? {
        guard let image = Renderer.export(doc) else { NSSound.beep(); return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = doc.pointSize // keeps Retina images at their on-screen size (144 dpi)
        guard let data = rep.representation(using: .png, properties: [:]) else { NSSound.beep(); return nil }
        return PNG(data: data, tiff: rep.tiffRepresentation)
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
            let url = try doc.fileURL ?? uniqueURL(for: doc.baseName)
            try png.data.write(to: url, options: .atomic) // atomic write drops xattrs -> re-apply below
            doc.fileURL = url
            if let c = doc.context { FileMetadata.apply(c, to: url) }
        } catch {
            NSLog("x-shot: save failed: \(error)")
        }
    }

    private static func uniqueURL(for base: String) throws -> URL {
        let folder = Settings.saveFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder.appendingPathComponent(base).appendingPathExtension("png")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base)-\(n)").appendingPathExtension("png")
            n += 1
        }
        return url
    }
}
