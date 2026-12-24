import AppKit
import SwiftUI

enum Settings {
    static let defaultFolder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("x-shot", isDirectory: true)

    private static var defaults: UserDefaults { .standard }

    static func registerDefaults() {
        defaults.register(defaults: [
            "saveToDisk": true,
            "saveHEIC": false,
            "saveFolder": defaultFolder.path,
            "watermarkEnabled": false,
            "watermarkText": "",
            "detectContext": true,
            "readBrowserURL": true,
            "aiNaming": true,
            "strokeSize": 1,
            "strokeColor": 0,
            "windowBackground": true,
        ])
    }

    static var saveToDisk: Bool { defaults.bool(forKey: "saveToDisk") }
    /// Files as HEIC instead of PNG (much smaller). The clipboard always gets PNG.
    static var saveHEIC: Bool { defaults.bool(forKey: "saveHEIC") }

    static var saveFolder: URL {
        let path = defaults.string(forKey: "saveFolder") ?? defaultFolder.path
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    static var watermarkEnabled: Bool { defaults.bool(forKey: "watermarkEnabled") }
    static var detectContext: Bool { defaults.bool(forKey: "detectContext") }
    static var readBrowserURL: Bool { defaults.bool(forKey: "readBrowserURL") }
    static var aiNaming: Bool { defaults.bool(forKey: "aiNaming") }

    /// Backdrop behind window captures; the editor checkbox remembers the last choice.
    static var windowBackground: Bool {
        get { defaults.bool(forKey: "windowBackground") }
        set { defaults.set(newValue, forKey: "windowBackground") }
    }

    /// Last chosen colour (index into Palette.colors), kept across captures and launches.
    static var strokeColor: NSColor {
        get { Palette.colors[min(max(defaults.integer(forKey: "strokeColor"), 0), Palette.colors.count - 1)] }
        set { defaults.set(Palette.colors.firstIndex(of: newValue) ?? 0, forKey: "strokeColor") }
    }

    /// Last chosen stroke width (index into Palette.sizes: S, M, L, XS), kept across captures and launches.
    static var strokeSize: CGFloat {
        get { Palette.sizes[min(max(defaults.integer(forKey: "strokeSize"), 0), Palette.sizes.count - 1)] }
        set { defaults.set(Palette.sizes.firstIndex(of: newValue) ?? 1, forKey: "strokeSize") }
    }

    static var watermarkText: String {
        (defaults.string(forKey: "watermarkText") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct SettingsView: View {
    @AppStorage("saveToDisk") private var saveToDisk = true
    @AppStorage("saveFolder") private var saveFolder = Settings.defaultFolder.path
    @AppStorage("saveHEIC") private var saveHEIC = false
    @AppStorage("watermarkEnabled") private var watermarkEnabled = false
    @AppStorage("watermarkText") private var watermarkText = ""
    @AppStorage("detectContext") private var detectContext = true
    @AppStorage("readBrowserURL") private var readBrowserURL = true
    @AppStorage("aiNaming") private var aiNaming = true
    private let aiStatus = AINaming.status

    var body: some View {
        Form {
            Section(L("Saving", "Speichern")) {
                Toggle(L("Save captures automatically", "Aufnahmen automatisch speichern"), isOn: $saveToDisk)
                HStack {
                    Text(saveFolder)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Change…", "Ändern…"), action: chooseFolder)
                }
                .disabled(!saveToDisk)
                Toggle(L("Save as HEIC instead of PNG", "Als HEIC statt PNG speichern"), isOn: $saveHEIC)
                    .disabled(!saveToDisk)
                Text(L("HEIC files are about 4× smaller. Some websites (e.g. GitHub) don't accept them. The clipboard always gets PNG.",
                       "HEIC-Dateien sind etwa 4× kleiner. Manche Websites (z. B. GitHub) nehmen sie nicht an. In die Zwischenablage kommt immer PNG."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(L("File name", "Dateiname")) {
                Toggle(L("Detect context (window title + text recognition)", "Kontext erkennen (Fenstertitel + Texterkennung)"), isOn: $detectContext)
                Toggle(L("Read the website address from the browser", "Website-Adresse aus dem Browser lesen"), isOn: $readBrowserURL)
                    .disabled(!detectContext)
                Toggle(L("AI topic in the file name (Apple Intelligence, on this Mac)", "Kurzbeschreibung per KI (Apple Intelligence, auf dem Mac)"), isOn: $aiNaming)
                    .disabled(!detectContext || !AINaming.isAvailable)
                if case let .unavailable(reason) = aiStatus {
                    Text(L("AI not available: \(reason) Files are named without AI.", "KI nicht verfügbar: \(reason) Es wird ohne KI benannt."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(detectContext
                     ? L("e.g. 2026-12-09_14-32-05_Chrome_github.com_fix-login-redirect.png\nEverything stays on this Mac. Recognized text and URL are also stored in the file’s Spotlight metadata.",
                         "z. B. 2026-12-09_14-32-05_Chrome_github.com_fix-login-redirect.png\nAlles lokal. Erkannter Text und URL landen zusätzlich in den Spotlight-Metadaten der Datei.")
                     : L("e.g. 2026-12-09_14-32-05_Chrome.png", "z. B. 2026-12-09_14-32-05_Chrome.png"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(L("Watermark", "Wasserzeichen")) {
                Toggle(L("Add by default", "Standardmäßig hinzufügen"), isOn: $watermarkEnabled)
                TextField(L("Text", "Text"), text: $watermarkText, prompt: Text(L("e.g. © Company", "z. B. © Firma")))
                Text(L("Bottom right. Can be switched per image in the editor.", "Unten rechts. Im Editor pro Bild ein- und ausschaltbar."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(L("Shortcuts", "Tastenkürzel")) {
                LabeledContent(L("Capture + annotate", "Aufnehmen + annotieren"), value: "⌃6")
                LabeledContent(L("Clipboard only", "Nur in die Zwischenablage"), value: "⌃⇧6")
                LabeledContent(L("Format for chat", "Für Chat formatieren"), value: "⌃7")
                LabeledContent(L("In the editor", "Im Editor"),
                               value: L("⏎ done · Esc discard · ⌘C copy · ⌘Z", "⏎ fertig · Esc verwerfen · ⌘C kopieren · ⌘Z"))
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: saveFolder)
        if panel.runModal() == .OK, let url = panel.url { saveFolder = url.path }
    }
}
