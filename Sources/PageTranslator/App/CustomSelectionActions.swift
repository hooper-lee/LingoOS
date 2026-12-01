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
