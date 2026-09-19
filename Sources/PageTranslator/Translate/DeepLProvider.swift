import Foundation

/// DeepL REST backend. High quality for European languages + Chinese/Japanese.
struct DeepLProvider: TranslateProvider {

    let id: ProviderID = .deepL
    let displayName = "DeepL"
    let requiresCredential = true

    static let limits = Chunker.Limits.deepL

    func isConfigured(_ config: ProviderConfig) -> Bool { !config.deepLKey.isEmpty }

    func translate(_ texts: [String],
                   source: TargetLanguage?,
                   target: TargetLanguage,
                   config: ProviderConfig) async throws -> [String] {
        guard isConfigured(config) else { throw TranslateError.notConfigured("DeepL API Key") }
        guard !texts.isEmpty else { return [] }

        let endpoint = config.deepLUsesFreeTier
            ? "https://api-free.deepl.com/v2/translate"
            : "https://api.deepl.com/v2/translate"

        let targetCode = Self.deepLTarget(target)

        let (lines, mapping) = Chunker.splitOversized(texts, limits: Self.limits)
        let chunks = Chunker.chunks(lines, limits: Self.limits)

        let translated = try await mapWithConcurrency(chunks, maxConcurrency: 4,
            onChunkDone: { done, total in
                TranslateProgress.shared.report(done: done, total: total, label: "第 \(done)/\(total) 块")
            }) { chunk -> [String] in
            var body: [String: Any] = [
                "text": chunk.texts,
                "target_lang": targetCode,
                "preserve_formatting": 1,
            ]
            // DeepL rejects region-qualified source codes for some languages; strip them.
            if let source {
                body["source_lang"] = DeepLProvider.deepLSource(source)
            }

            let data = try JSONSerialization.data(withJSONObject: body, options: [])
            var request = URLRequest(url: URL(string: endpoint)!)
            request.httpMethod = "POST"
            request.timeoutInterval = 45
            request.setValue("DeepL-Auth-Key \(config.deepLKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = data

            let (responseData, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw TranslateError.badResponse("非 HTTP 响应")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw TranslateError.http(
                    status: http.statusCode,
                    body: String(data: responseData, encoding: .utf8) ?? "")
            }
            return try DeepLProvider.parse(responseData, expected: chunk.texts.count)
        }

        return Chunker.rejoin(translated: translated.flatMap { $0 }, mapping: mapping)
    }

    private static func parse(_ data: Data, expected: Int) throws -> [String] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let translations = object["translations"] as? [[String: Any]] else {
            throw TranslateError.badResponse(String(data: data.prefix(200), encoding: .utf8) ?? "")
        }
        let texts = translations.compactMap { $0["text"] as? String }
        guard texts.count == expected else {
            // DeepL occasionally splits on newlines; pad rather than fail the whole page.
            if texts.isEmpty { throw TranslateError.badResponse("DeepL 返回了 0 条结果") }
            var padded = texts
            while padded.count < expected { padded.append("") }
            return Array(padded.prefix(expected))
        }
        return texts
    }

    /// DeepL wants bare language codes for source (no region), except EN-GB/EN-US/PT-BR/PT-PT.
    private static func deepLSource(_ language: TargetLanguage) -> String {
        switch language.code {
        case "en": return "EN"
        case "pt-BR": return "PT-BR"
        case "zh-Hans": return "ZH"
        case "zh-Hant": return "ZH"   // DeepL does not distinguish; ZH -> simplified output
        default: return language.code.uppercased()
        }
    }

    private static func deepLTarget(_ language: TargetLanguage) -> String {
        switch language.code {
        case "en": return "EN-US"
        case "en-GB": return "EN-GB"
        case "pt-BR": return "PT-BR"
        case "zh-Hans", "zh-Hant": return "ZH"
        default: return language.code.uppercased()
        }
    }

    /// Live check of the stored key; used by the settings screen.
    static func verify(key: String, freeTier: Bool) async throws -> String {
        let endpoint = freeTier ? "https://api-free.deepl.com/v2/usage" : "https://api.deepl.com/v2/usage"
        var request = URLRequest(url: URL(string: endpoint)!)
        request.setValue("DeepL-Auth-Key \(key)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw TranslateError.http(status: code, body: String(data: data, encoding: .utf8) ?? "")
        }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let used = object["character_count"] as? Int,
           let limit = object["character_limit"] as? Int {
            return "已用 \(used) / \(limit) 字符"
        }
        return "连接正常"
    }
}
