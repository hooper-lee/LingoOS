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
        if config.localOnly {
            return [.apple]
        }
        var unique: [ProviderID] = []
        let sourceList = selected.isEmpty ? ProviderID.allCases : selected
        for id in sourceList where !unique.contains(id) {
            unique.append(id)
        }
        let configured = unique.filter { provider($0).isConfigured(config) }
        if !configured.isEmpty {
            return configured
        }
        return provider(.apple).isConfigured(config) ? [.apple] : unique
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
        if config.localOnly && providerID != .apple {
            throw TranslateError.notConfigured("仅本地模式已开启，已跳过云端引擎")
        }
        let backend = provider(providerID)
        guard backend.isConfigured(config) else {
            throw TranslateError.notConfigured(backend.displayName)
        }
        let context = [providerID == .openAI ? "openAI-numbered-v3" : providerID.rawValue,
                       config.openAIBaseURL, config.openAIModel,
                       config.llmStyle.rawValue, config.glossary,
                       String(config.localOnly)].joined(separator: "\u{1F}")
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
