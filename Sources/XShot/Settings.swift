import AppKit
import SwiftUI

enum Settings {
    static let defaultFolder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("x-shot", isDirectory: true)

    private static var defaults: UserDefaults { .standard }

    static func registerDefaults() {
        defaults.register(defaults: [
            "saveToDisk": true,
            "saveFolder": defaultFolder.path,
            "watermarkEnabled": false,
            "watermarkText": "",
            "detectContext": true,
            "readBrowserURL": true,
            "aiNaming": true,
        ])
    }

    static var saveToDisk: Bool { defaults.bool(forKey: "saveToDisk") }

    static var saveFolder: URL {
        let path = defaults.string(forKey: "saveFolder") ?? defaultFolder.path
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    static var watermarkEnabled: Bool { defaults.bool(forKey: "watermarkEnabled") }
    static var detectContext: Bool { defaults.bool(forKey: "detectContext") }
    static var readBrowserURL: Bool { defaults.bool(forKey: "readBrowserURL") }
    static var aiNaming: Bool { defaults.bool(forKey: "aiNaming") }

    static var watermarkText: String {
        (defaults.string(forKey: "watermarkText") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct SettingsView: View {
    @AppStorage("saveToDisk") private var saveToDisk = true
    @AppStorage("saveFolder") private var saveFolder = Settings.defaultFolder.path
    @AppStorage("watermarkEnabled") private var watermarkEnabled = false
    @AppStorage("watermarkText") private var watermarkText = ""
    @AppStorage("detectContext") private var detectContext = true
    @AppStorage("readBrowserURL") private var readBrowserURL = true
    @AppStorage("aiNaming") private var aiNaming = true
    private let aiStatus = AINaming.status

    var body: some View {
        Form {
            Section("Speichern") {
                Toggle("Aufnahmen automatisch als PNG speichern", isOn: $saveToDisk)
                HStack {
                    Text(saveFolder)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Ändern…", action: chooseFolder)
                }
                .disabled(!saveToDisk)
            }
            Section("Dateiname") {
                Toggle("Kontext erkennen (Fenstertitel + Texterkennung)", isOn: $detectContext)
                Toggle("Website-Adresse aus dem Browser lesen", isOn: $readBrowserURL)
                    .disabled(!detectContext)
                Toggle("Kurzbeschreibung per KI (Apple Intelligence, auf dem Mac)", isOn: $aiNaming)
                    .disabled(!detectContext || !AINaming.isAvailable)
                if case let .unavailable(reason) = aiStatus {
                    Text("KI nicht verfügbar: \(reason) Es wird ohne KI benannt.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(detectContext
                     ? "z. B. 2026-12-09_14-32-05_Chrome_github.com_fix-login-redirect.png\nAlles lokal. Erkannter Text und URL landen zusätzlich in den Spotlight-Metadaten der Datei."
                     : "z. B. 2026-12-09_14-32-05_Chrome.png")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Wasserzeichen") {
                Toggle("Standardmäßig hinzufügen", isOn: $watermarkEnabled)
                TextField("Text", text: $watermarkText, prompt: Text("z. B. © Firma"))
                Text("Unten rechts. Im Editor pro Bild ein- und ausschaltbar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Tastenkürzel") {
                LabeledContent("Aufnehmen + annotieren", value: "⌃6")
                LabeledContent("Nur in die Zwischenablage", value: "⌃⇧6")
                LabeledContent("Im Editor", value: "⏎ fertig · Esc verwerfen · ⌘C kopieren · ⌘Z")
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
