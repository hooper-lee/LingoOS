import Foundation

/// A translation backend. Implementations must be `Sendable`: they run off the main actor and
/// receive an immutable `ProviderConfig` snapshot instead of the live settings object.
protocol TranslateProvider: Sendable {
    var id: ProviderID { get }
    var displayName: String { get }
    /// Whether the user must supply a credential before this backend can be used.
    var requiresCredential: Bool { get }
    /// Cheap check so the UI can warn before a request is made.
    func isConfigured(_ config: ProviderConfig) -> Bool

    func translate(_ texts: [String],
                   source: TargetLanguage?,
                   target: TargetLanguage,
                   config: ProviderConfig) async throws -> [String]
}

enum ProviderID: String, Codable, CaseIterable, Identifiable, Sendable {
    case apple
    case deepL
    case openAI

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .apple: return "Apple 翻译（离线 / 免费）"
        case .deepL: return "DeepL"
        case .openAI: return "LLM（OpenAI 兼容）"
        }
    }

    var shortName: String {
        switch self {
        case .apple: return "Apple"
        case .deepL: return "DeepL"
        case .openAI: return "LLM"
        }
    }
}

enum TranslateError: LocalizedError {
    case notConfigured(String)
    case http(status: Int, body: String)
    case badResponse(String)
    case unsupportedPair(String)
    case allProvidersFailed([String])

    var errorDescription: String? {
        switch self {
        case .notConfigured(let what):
            return "\(what) 尚未配置，请到「设置」里填写。"
        case .http(let status, let body):
            let trimmed = body.count > 300 ? String(body.prefix(300)) + "…" : body
            return "请求失败 (HTTP \(status)): \(trimmed)"
        case .badResponse(let detail):
            return "返回内容无法解析：\(detail)"
        case .unsupportedPair(let detail):
            return detail
        case .allProvidersFailed(let reasons):
            return "所有翻译后端都失败了：\n" + reasons.joined(separator: "\n")
        }
    }
}
