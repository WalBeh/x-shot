import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Stage 4: a short topic for the file name from Apple's on-device language model.
///
/// Compatibility:
/// - built with an SDK without FoundationModels -> compiled out, stages 1–3 only
/// - running on macOS < 26, or without Apple Intelligence -> `status` is unavailable, stages 1–3 only
/// The framework is weak-linked (see build.sh), so the app still launches on macOS 14/15.
enum AINaming {
    enum Status {
        case available
        case unavailable(String)
    }

    static var status: Status {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(.deviceNotEligible):
                return .unavailable("Dieser Mac unterstützt Apple Intelligence nicht.")
            case .unavailable(.appleIntelligenceNotEnabled):
                return .unavailable("Apple Intelligence ist ausgeschaltet (Systemeinstellungen → Apple Intelligence & Siri).")
            case .unavailable(.modelNotReady):
                return .unavailable("Das Modell wird gerade geladen – später erneut versuchen.")
            case .unavailable:
                return .unavailable("Apple Intelligence ist nicht verfügbar.")
            }
        }
        return .unavailable("Benötigt macOS 26 oder neuer mit Apple Intelligence.")
        #else
        return .unavailable("In diesem Build nicht enthalten (mit älterem SDK gebaut).")
        #endif
    }

    static var isAvailable: Bool {
        if case .available = status { return true }
        return false
    }

    /// 2–5 words describing the screenshot, or nil (unavailable, refused, failed).
    static func topic(for context: ShotContext) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard isAvailable else { return nil }
            return await OnDeviceNamer.topic(for: context)
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
private enum OnDeviceNamer {
    static let instructions = """
        Du benennst Screenshot-Dateien. Antworte ausschließlich mit 2 bis 5 Wörtern, die knapp beschreiben, \
        worum es im Screenshot geht, zum Beispiel "Login Fehler 500" oder "Pricing Tabelle Entwurf". \
        Verwende die Sprache des Inhalts. Keine Anführungszeichen, keine Satzzeichen, kein Datum, keinen App-Namen.
        """

    static func topic(for c: ShotContext) async -> String? {
        var facts: [String] = []
        if let app = c.appName { facts.append("App: \(app)") }
        if let title = c.windowTitle { facts.append("Fenstertitel: \(title)") }
        if let url = c.url { facts.append("URL: \(url.absoluteString)") }
        let text = c.ocrLines.joined(separator: "\n")
        if !text.isEmpty { facts.append("Text im Screenshot:\n\(text.prefix(1500))") }
        guard c.windowTitle != nil || !text.isEmpty else { return nil }

        let session = LanguageModelSession(instructions: instructions)
        do {
            let response = try await session.respond(
                to: facts.joined(separator: "\n"),
                options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 24))
            let line = response.content.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            let cleaned = line.trimmingCharacters(in: CharacterSet(charactersIn: "\"'„“”.:").union(.whitespaces))
            return cleaned.isEmpty ? nil : cleaned
        } catch {
            NSLog("x-shot: on-device naming failed: \(error)")
            return nil
        }
    }
}
#endif
