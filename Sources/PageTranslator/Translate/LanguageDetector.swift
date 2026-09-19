import Foundation
import NaturalLanguage

/// Detects the dominant language of a blob of text using `NaturalLanguage`.
enum LanguageDetector {

    /// Returns a `TargetLanguage` from the catalog when the detection is confident, else `nil`.
    static func detect(from texts: [String]) -> TargetLanguage? {
        let sample = texts
            .prefix(40)
            .joined(separator: "\n")
            .prefix(4_000)
        guard !sample.isEmpty else { return nil }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(sample))

        let hypotheses = recognizer.languageHypotheses(withMaximum: 4)
        guard let (language, confidence) = hypotheses.max(by: { $0.value < $1.value }),
              confidence > 0.35 else { return nil }

        return match(language)
    }

    /// Maps a `Locale.Language` (as reported by the Translation framework) onto our catalog.
    static func match(_ language: Locale.Language) -> TargetLanguage? {
        guard let primary = language.languageCode?.identifier.lowercased(), !primary.isEmpty else { return nil }
        var candidate = primary
        if let script = language.script?.identifier { candidate += "-" + script }
        if let region = language.region?.identifier { candidate += "-" + region.lowercased() }
        if let hit = TargetLanguage.catalog.first(where: { $0.code.lowercased() == candidate }) { return hit }
        return fromHTMLLang(primary)
    }

    /// Maps an `NLLanguage` onto the closest entry in our catalog.
    static func match(_ language: NLLanguage) -> TargetLanguage? {
        let raw = language.rawValue
        let lower = raw.lowercased()

        // Direct hits first.
        if let exact = TargetLanguage.catalog.first(where: { $0.code.lowercased() == lower }) { return exact }

        // Chinese: NaturalLanguage reports "zh-Hans" / "zh-Hant" / "zh".
        if lower.hasPrefix("zh") {
            if lower.contains("hant") { return TargetLanguage.find("zh-Hant") }
            return TargetLanguage.find("zh-Hans")
        }
        if lower.hasPrefix("en") { return TargetLanguage.find("en") }
        if lower.hasPrefix("pt") { return TargetLanguage.find("pt-BR") }

        // Prefix match on the primary subtag.
        let primary = lower.split(separator: "-").first.map(String.init) ?? lower
        return TargetLanguage.catalog.first { $0.code.lowercased().hasPrefix(primary) }
    }

    /// Best-effort mapping from an HTML `lang` attribute ("en-US", "zh-CN", …).
    static func fromHTMLLang(_ value: String?) -> TargetLanguage? {
        guard let value, !value.isEmpty else { return nil }
        let lower = value.lowercased()
        if lower.hasPrefix("zh") {
            if lower.contains("hant") || lower.contains("tw") || lower.contains("hk") || lower.contains("mo") {
                return TargetLanguage.find("zh-Hant")
            }
            return TargetLanguage.find("zh-Hans")
        }
        if let exact = TargetLanguage.catalog.first(where: { $0.code.lowercased() == lower }) { return exact }
        let primary = lower.split(separator: "-").first.map(String.init) ?? lower
        return TargetLanguage.catalog.first { $0.code.lowercased() == primary }
    }
}
