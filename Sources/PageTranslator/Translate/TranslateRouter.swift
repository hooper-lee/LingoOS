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

    struct EngineComparisonItem: Identifiable, Sendable, Equatable {
        enum State: Sendable, Equatable {
            case loading
            case done(String)
            case failed(String)
            case unconfigured
        }
        let id: ProviderID
        let displayName: String
        var state: State
    }

    static let registry: [ProviderID: any TranslateProvider] = [
        .apple: AppleTranslateProvider(),
        .deepL: DeepLProvider(),
        .openAI: OpenAICompatibleProvider(),
    ]

    static func provider(_ id: ProviderID) -> any TranslateProvider {
        registry[id] ?? AppleTranslateProvider()
    }

    static func compareTargets(selected: [ProviderID], config: ProviderConfig) -> [ProviderID] {
        [.openAI]
    }

    static func translateSingle(providerID: ProviderID,
                                text: String,
                                source: TargetLanguage?,
                                target: TargetLanguage,
                                config: ProviderConfig) async throws -> String {
        let detected = source ?? LanguageDetector.detect(from: [text])
        if let detected, detected.code == target.code {
            return text
        }
        let backend = provider(.openAI)
        guard backend.isConfigured(config) else {
            throw TranslateError.notConfigured("LLM 翻译模型（请到「设置 → 翻译后端」填写 Base URL、模型名与 API Key）")
        }
        let context = ["openAI-numbered-v3",
                       config.openAIBaseURL, config.openAIModel,
                       config.llmStyle.rawValue, config.glossary,
                       "false"].joined(separator: "\u{1F}")
        let output = try await TranslationCache.shared.translate(
            texts: [text],
            source: detected?.code,
            target: target.code,
            context: context
        ) { missing in
            try await backend.translate(missing, source: detected, target: target, config: config)
        }
        guard let first = output.first else {
            throw TranslateError.badResponse("\(backend.displayName) 未返回译文")
        }
        return first
    }

    static func translate(texts: [String],
                          source: TargetLanguage?,
                          target: TargetLanguage,
                          preferred: ProviderID,
                          fallbackToApple: Bool,
                          config: ProviderConfig) async throws -> Result {

        let detected = source ?? LanguageDetector.detect(from: texts)
        if let detected, detected.code == target.code {
            return Result(texts: texts, providerUsed: .openAI, sourceDetected: detected,
                          notes: ["内容已是\(target.name)，保留原文。"] )
        }
        guard !texts.isEmpty else {
            return Result(texts: [], providerUsed: .openAI, sourceDetected: detected, notes: [])
        }

        let backend = provider(.openAI)
        guard backend.isConfigured(config) else {
            throw TranslateError.notConfigured("LLM 翻译模型（请到「设置 → 翻译后端」填写 Base URL、模型名与 API Key）")
        }
        do {
            let context = ["openAI-numbered-v3", config.openAIBaseURL, config.openAIModel,
                           config.llmStyle.rawValue, config.glossary, "false"].joined(separator: "\u{1F}")
            let output = try await TranslationCache.shared.translate(texts: texts, source: detected?.code,
                target: target.code, context: context) { missing in
                try await backend.translate(missing, source: detected, target: target, config: config)
            }
            guard output.count == texts.count else {
                throw TranslateError.badResponse("\(backend.displayName)：返回条数不匹配（\(output.count)/\(texts.count)）")
            }
            return Result(texts: output, providerUsed: .openAI, sourceDetected: detected, notes: [])
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.warn("translate via LLM failed: \(error.localizedDescription)")
            throw error
        }
    }
}
