import Foundation

/// UI language follows the system: German if German is the first preferred language, else English.
enum Lang {
    static let isGerman = Locale.preferredLanguages.first?.hasPrefix("de") ?? false
}

/// Inline translation, English first: `L("Settings…", "Einstellungen…")`.
func L(_ en: String, _ de: String) -> String { Lang.isGerman ? de : en }
