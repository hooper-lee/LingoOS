import Foundation
import Translation

/// On-device translation via Apple's `Translation` framework. Free, private, offline.
///
/// Two execution paths, chosen at runtime:
///
///  * **direct** — `TranslationSession(installedSource:target:)` (macOS 26+), used when the
///    offline pack for the pair is already downloaded. No UI, lowest latency.
///  * **bridged** — the SwiftUI `.translationTask` API, used on macOS 15 or when the pack is
///    missing. The system then offers to download it, so the backend works on a fresh machine.
///
/// Availability-gated code lives in `@available` statics entered through an explicit
/// `#available` check, because availability context does not propagate into `@escaping` closures.
struct AppleTranslateProvider: TranslateProvider {

    let id: ProviderID = .apple
    let displayName = "Apple 翻译（离线 / 免费）"
    let requiresCredential = false

    static let limits = Chunker.Limits.apple

    func isConfigured(_ config: ProviderConfig) -> Bool { true }

    func translate(_ texts: [String],
                   source: TargetLanguage?,
                   target: TargetLanguage,
                   config: ProviderConfig) async throws -> [String] {
        guard !texts.isEmpty else { return [] }

        let sourceLanguage = source ?? LanguageDetector.detect(from: texts)
        guard let sourceLanguage else {
            throw TranslateError.unsupportedPair(
                "无法自动识别原文语言。请在设置里手动指定源语言，或改用 DeepL / LLM 后端。")
        }
        if sourceLanguage.code == target.code { return texts }

        let src = sourceLanguage.localeLanguage
        let dst = target.localeLanguage

        let (lines, mapping) = Chunker.splitOversized(texts, limits: Self.limits)

        if #available(macOS 26.0, *), await Self.isInstalled(source: src, target: dst) {
            let chunks = Chunker.chunks(lines, limits: Self.limits)
            let perChunk: [[String]] = try await mapWithConcurrency(chunks, maxConcurrency: 2,
                onChunkDone: { done, total in
                    TranslateProgress.shared.report(done: done, total: total, label: "第 \(done)/\(total) 块")
                }) { chunk in
                try await withTimeout(90) { () -> [String] in
                    guard #available(macOS 26.0, *) else {
                        throw TranslateError.unsupportedPair("Apple 翻译需要 macOS 26+")
                    }
                    return try await AppleTranslateProvider.translateChunk(chunk, source: src, target: dst)
                }
            }
            return Chunker.rejoin(translated: perChunk.flatMap { $0 }, mapping: mapping)
        }

        if #available(macOS 26.0, *), await Self.isUnsupported(source: src, target: dst) {
            throw TranslateError.unsupportedPair(
                "Apple 翻译不支持 \(sourceLanguage.name) → \(target.name)。请改用 DeepL 或 LLM 后端。")
        }

        // Pack missing (or macOS 15, where the direct session API does not exist).
        //
        // Deliberately do NOT wait on the SwiftUI `.translationTask` download flow here: the
        // system download needs a user click that may never come, which made the panel sit on
        // "翻译中" for minutes. Fail fast with the two concrete ways out instead; the explicit
        // 「下载当前语言对的离线包」 button in Settings drives the download on purpose.
        throw TranslateError.unsupportedPair("""
        Apple 离线语言包「\(sourceLanguage.name) → \(target.name)」尚未下载。
        二选一：
        · 菜单栏 📖 → 设置… → 权限与关于 → 「下载当前语言对的离线包」（下载一次后永久离线可用）
        · 或把「翻译后端」切换为 DeepL / LLM（设置… → 翻译后端）
        """)
    }

    // MARK: - Availability

    @available(macOS 26.0, *)
    private static func isInstalled(source: Locale.Language, target: Locale.Language) async -> Bool {
        await LanguageAvailability().status(from: source, to: target) == .installed
    }

    @available(macOS 26.0, *)
    private static func isUnsupported(source: Locale.Language, target: Locale.Language) async -> Bool {
        await LanguageAvailability().status(from: source, to: target) == .unsupported
    }

    /// `.installed` / `.supported` (downloadable) / `.unsupported`.
    static func availability(source: Locale.Language, target: Locale.Language) async -> String {
        guard #available(macOS 26.0, *) else { return "需要 macOS 26+ 才能查询" }
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed: return "已下载，可直接离线使用"
        case .supported: return "支持，但离线语言包尚未下载"
        default: return "不支持该语言对"
        }
    }

    // MARK: - Direct path (macOS 26+)

    @available(macOS 26.0, *)
    private static func translateChunk(_ chunk: Chunker.Chunk,
                                       source: Locale.Language,
                                       target: Locale.Language) async throws -> [String] {
        let session = TranslationSession(installedSource: source, target: target)

        let requests = chunk.indices.enumerated().map { position, identifier in
            TranslationSession.Request(sourceText: chunk.texts[position], clientIdentifier: String(identifier))
        }
        let responses = try await session.translations(from: requests)

        var byIdentifier: [String: String] = [:]
        byIdentifier.reserveCapacity(responses.count)
        for response in responses {
            if let key = response.clientIdentifier { byIdentifier[key] = response.targetText }
        }

        var out: [String] = []
        out.reserveCapacity(chunk.texts.count)
        for (position, text) in chunk.texts.enumerated() {
            if let hit = byIdentifier[String(chunk.indices[position])] {
                out.append(hit)
            } else if position < responses.count {
                out.append(responses[position].targetText)
            } else {
                out.append(text)
            }
        }
        return out
    }

    // MARK: - Supported languages

    /// Which catalog languages Apple's engine offers on this machine.
    static func supportedLanguages() async -> Set<String> {
        guard #available(macOS 26.0, *) else { return [] }
        return await installedLanguages()
    }

    @available(macOS 26.0, *)
    private static func installedLanguages() async -> Set<String> {
        let languages = await LanguageAvailability().supportedLanguages
        var codes = Set<String>()
        for language in languages {
            if let match = LanguageDetector.match(language) { codes.insert(match.code) }
        }
        return codes
    }
}
