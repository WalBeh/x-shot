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
                return .unavailable(L("This Mac doesn’t support Apple Intelligence.", "Dieser Mac unterstützt Apple Intelligence nicht."))
            case .unavailable(.appleIntelligenceNotEnabled):
                return .unavailable(L("Apple Intelligence is turned off (System Settings → Apple Intelligence & Siri).", "Apple Intelligence ist ausgeschaltet (Systemeinstellungen → Apple Intelligence & Siri)."))
            case .unavailable(.modelNotReady):
                return .unavailable(L("The model is still downloading – try again later.", "Das Modell wird gerade geladen – später erneut versuchen."))
            case .unavailable:
                return .unavailable(L("Apple Intelligence is not available.", "Apple Intelligence ist nicht verfügbar."))
            }
        }
        return .unavailable(L("Needs macOS 26 or later with Apple Intelligence.", "Benötigt macOS 26 oder neuer mit Apple Intelligence."))
        #else
        return .unavailable(L("Not included in this build (built with an older SDK).", "In diesem Build nicht enthalten (mit älterem SDK gebaut)."))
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
        Du benennst Screenshot-Dateien nach ihrem inhaltlichen Thema. Leite es aus Fenstertitel und \
        sichtbarem Text ab (der Text kann ein Ausschnitt sein) und erfinde nichts. Verwende die Sprache des Inhalts.
        """

    /// Guided generation with a runtime schema (no @Generable macro, so it builds with the Command Line Tools).
    static let schema: GenerationSchema? = {
        let root = DynamicGenerationSchema(name: "ScreenshotName", properties: [
            DynamicGenerationSchema.Property(
                name: "topic",
                description: "2 bis 5 Wörter, die das Thema nennen, ohne App-Namen, Datum oder Satzzeichen",
                schema: DynamicGenerationSchema(type: String.self)),
        ])
        return try? GenerationSchema(root: root, dependencies: [])
    }()

    /// Meta answers about the image instead of its topic -> fall back to title / OCR.
    static let metaWords = ["fehlt", "kein text", "keine text", "unbekannt", "nicht erkennbar", "unklar",
                            "screenshot", "bildschirmfoto", "missing", "unknown", "no text"]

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
            guard let schema else { return nil }
            let response = try await session.respond(
                to: facts.joined(separator: "\n"), schema: schema,
                options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 40))
            let topic = try response.content.value(String.self, forProperty: "topic")
            let line = topic.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            let cleaned = line.trimmingCharacters(in: CharacterSet(charactersIn: "\"'„“”.:").union(.whitespaces))
            let lower = cleaned.lowercased()
            guard !cleaned.isEmpty, cleaned.split(separator: " ").count <= 8,
                  !metaWords.contains(where: lower.contains) else { return nil }
            return cleaned
        } catch {
            NSLog("x-shot: on-device naming failed: \(error)")
            return nil
        }
    }
}
#endif
