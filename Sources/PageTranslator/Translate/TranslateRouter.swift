import Foundation

/// Picks a backend, runs it, and degrades gracefully when the primary choice fails.
struct TranslateRouter: Sendable {

    struct Result: Sendable {
        let texts: [String]
        let providerUsed: ProviderID
        let sourceDetected: TargetLanguage?
        /// Non-fatal notes worth showing in the UI ("已回退到 Apple 翻译" etc.).
        let notes: [String]
    }

    static let registry: [ProviderID: any TranslateProvider] = [
        .apple: AppleTranslateProvider(),
        .deepL: DeepLProvider(),
        .openAI: OpenAICompatibleProvider(),
    ]

    static func provider(_ id: ProviderID) -> any TranslateProvider {
        registry[id] ?? AppleTranslateProvider()
    }

    static func translate(texts: [String],
                          source: TargetLanguage?,
                          target: TargetLanguage,
                          preferred: ProviderID,
                          fallbackToApple: Bool,
                          config: ProviderConfig) async throws -> Result {

        let detected = source ?? LanguageDetector.detect(from: texts)
        if let detected, detected.code == target.code {
            return Result(texts: texts, providerUsed: preferred, sourceDetected: detected,
                          notes: ["内容已是\(target.name)，保留原文。"] )
        }
        guard !texts.isEmpty else {
            return Result(texts: [], providerUsed: preferred, sourceDetected: detected, notes: [])
        }

        var order: [ProviderID] = config.localOnly ? [.apple] : [preferred]
        if !config.localOnly && fallbackToApple && preferred != .apple { order.append(.apple) }

        var failures: [String] = []
        for (index, id) in order.enumerated() {
            let backend = provider(id)
            guard backend.isConfigured(config) else {
                failures.append("\(backend.displayName)：未配置")
                continue
            }
            do {
                let context = [id == .openAI ? "openAI-numbered-v3" : id.rawValue, config.openAIBaseURL, config.openAIModel,
                               config.llmStyle.rawValue, config.glossary, String(config.localOnly)].joined(separator: "\u{1F}")
                let output = try await TranslationCache.shared.translate(texts: texts, source: detected?.code,
                    target: target.code, context: context) { missing in
                    try await backend.translate(missing, source: detected, target: target, config: config)
                }
                guard output.count == texts.count else {
                    failures.append("\(backend.displayName)：返回条数不匹配（\(output.count)/\(texts.count)）")
                    continue
                }
                var notes: [String] = []
                if index > 0 { notes.append("已从 \(provider(preferred).displayName) 回退到 \(backend.displayName)") }
                return Result(texts: output, providerUsed: id, sourceDetected: detected, notes: notes)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                Log.warn("translate via \(id.rawValue) failed: \(error.localizedDescription)")
                failures.append("\(backend.displayName)：\(error.localizedDescription)")
            }
        }
        throw TranslateError.allProvidersFailed(failures)
    }
}
