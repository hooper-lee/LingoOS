import Foundation

/// User-configured prompt action surfaced on the floating selection toolbar.
struct CustomSelectionAction: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var title: String
    var icon: String = "wand.and.stars"
    var prompt: String
    var enabled: Bool = true

    static let iconChoices: [String] = [
        "wand.and.stars",
        "list.bullet.rectangle",
        "chevron.left.forwardslash.chevron.right",
        "envelope",
        "lightbulb",
        "checkmark.seal",
        "doc.text",
        "globe",
        "text.quote",
        "sparkles",
    ]

    static func iconDisplayName(for symbol: String) -> String {
        switch symbol {
        case "wand.and.stars": return "魔法棒"
        case "list.bullet.rectangle": return "要点列表"
        case "chevron.left.forwardslash.chevron.right": return "代码"
        case "envelope": return "邮件"
        case "lightbulb": return "灵感"
        case "checkmark.seal": return "校对"
        case "doc.text": return "文档"
        case "globe": return "语言"
        case "text.quote": return "引用"
        case "sparkles": return "星标"
        default: return symbol
        }
    }

    static let defaultActions: [CustomSelectionAction] = [
        CustomSelectionAction(
            title: "提炼要点",
            icon: "list.bullet.rectangle",
            prompt: "请用简体中文提炼这段内容的核心要点，控制在 3-5 条简洁列表，不要多余开场白。"
        ),
        CustomSelectionAction(
            title: "解释代码",
            icon: "chevron.left.forwardslash.chevron.right",
            prompt: "请用简体中文清晰解释这段代码或技术术语的作用、关键逻辑与潜在注意点。"
        ),
    ]
}
