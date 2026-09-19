import Foundation

/// A language the user can translate *to* (or auto-detect *from*).
struct TargetLanguage: Identifiable, Hashable, Codable, Sendable {
    /// BCP-47 style code used by the Translation framework / DeepL / LLM prompts.
    let code: String
    /// Name shown in the menu, in Chinese.
    let name: String
    /// Native name, shown as a subtitle.
    let localName: String

    var id: String { code }

    /// `Locale.Language` for Apple's Translation framework.
    var localeLanguage: Locale.Language {
        // Split region subtags such as "zh-Hans" properly.
        Locale.Language(identifier: code)
    }

    /// Code DeepL expects (it uses `ZH` for Chinese, `PT-BR`, ...).
    var deepLCode: String {
        switch code {
        case "zh-Hans": return "ZH"
        case "pt-BR": return "PT-BR"
        case "en-GB": return "EN-GB"
        case "en": return "EN-US"
        default: return code.uppercased()
        }
    }

    static let auto = TargetLanguage(code: "auto", name: "自动检测", localName: "Auto")

    static let catalog: [TargetLanguage] = [
        .init(code: "zh-Hans", name: "简体中文", localName: "Chinese (Simplified)"),
        .init(code: "zh-Hant", name: "繁體中文", localName: "Chinese (Traditional)"),
        .init(code: "en",      name: "英语",     localName: "English"),
        .init(code: "ja",      name: "日语",     localName: "日本語"),
        .init(code: "ko",      name: "韩语",     localName: "한국어"),
        .init(code: "fr",      name: "法语",     localName: "Français"),
        .init(code: "de",      name: "德语",     localName: "Deutsch"),
        .init(code: "es",      name: "西班牙语", localName: "Español"),
        .init(code: "pt-BR",   name: "葡萄牙语(巴西)", localName: "Português (BR)"),
        .init(code: "ru",      name: "俄语",     localName: "Русский"),
        .init(code: "it",      name: "意大利语", localName: "Italiano"),
        .init(code: "ar",      name: "阿拉伯语", localName: "العربية"),
        .init(code: "th",      name: "泰语",     localName: "ไทย"),
        .init(code: "vi",      name: "越南语",   localName: "Tiếng Việt"),
        .init(code: "id",      name: "印尼语",   localName: "Indonesia"),
        .init(code: "tr",      name: "土耳其语", localName: "Türkçe"),
        .init(code: "nl",      name: "荷兰语",   localName: "Nederlands"),
        .init(code: "pl",      name: "波兰语",   localName: "Polski"),
    ]

    static func find(_ code: String) -> TargetLanguage? {
        catalog.first { $0.code == code }
    }
}
