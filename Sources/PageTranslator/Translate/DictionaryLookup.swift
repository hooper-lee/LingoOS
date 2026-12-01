import Foundation
import CoreServices

struct DictionaryEntry: Codable, Sendable, Equatable {
    struct Definition: Codable, Sendable, Equatable, Identifiable {
        var id: String { partOfSpeech + "|" + meanings.joined(separator: ";") }
        var partOfSpeech: String
        var meanings: [String]
    }

    struct Phrase: Codable, Sendable, Equatable, Identifiable {
        var id: String { phrase }
        var phrase: String
        var meaning: String
    }

    struct Example: Codable, Sendable, Equatable, Identifiable {
        var id: String { source }
        var source: String
        var translation: String
    }

    var word: String
    var phoneticUS: String?
    var phoneticUK: String?
    var definitions: [Definition]
    var phrases: [Phrase]
    var examples: [Example]
    var synonyms: [String]
    var sourceLabel: String
}

enum DictionaryLookup {

    static func isLookupCandidate(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 40,
              trimmed.rangeOfCharacter(from: .newlines) == nil else { return false }

        let lowered = trimmed.lowercased()
        if lowered.contains("http://") || lowered.contains("https://") || lowered.contains("www.") || lowered.contains("@") {
            return false
        }

        let sentencePunctuation = CharacterSet(charactersIn: ".?!。？！,;；:")
        if trimmed.rangeOfCharacter(from: sentencePunctuation) != nil {
            return false
        }

        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return false }

        if (1...2).contains(tokens.count),
           tokens.allSatisfy({ token in
               token.range(of: #"^[A-Za-z][A-Za-z'\-]*$"#, options: .regularExpression) != nil
           }) {
            return true
        }

        if tokens.count == 1 {
            let word = tokens[0]
            if (1...4).contains(word.count),
               word.unicodeScalars.allSatisfy({ isCJKIdeograph($0.value) }) {
                return true
            }
        }
        return false
    }

    private static func isCJKIdeograph(_ value: UInt32) -> Bool {
        (0x4E00...0x9FFF).contains(value)
            || (0x3400...0x4DBF).contains(value)
            || (0xF900...0xFAFF).contains(value)
    }

    static func systemDefinition(for word: String) -> String? {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let range = CFRange(location: 0, length: (trimmed as NSString).length)
        guard let raw = DCSCopyTextDefinition(nil, trimmed as CFString, range)?.takeRetainedValue() as String? else {
            return nil
        }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private struct RawDTO: Decodable {
        struct RawDef: Decodable {
            var partOfSpeech: String?
            var meanings: [String]?
        }
        struct RawPhrase: Decodable {
            var phrase: String?
            var meaning: String?
        }
        struct RawExample: Decodable {
            var source: String?
            var translation: String?
        }
        var word: String?
        var phoneticUS: String?
        var phoneticUK: String?
        var definitions: [RawDef]?
        var phrases: [RawPhrase]?
        var examples: [RawExample]?
        var synonyms: [String]?
    }

    static func parseJSON(_ raw: String, fallbackWord: String) throws -> DictionaryEntry {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            let lines = cleaned.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count >= 2 {
                cleaned = lines.dropFirst().joined(separator: "\n")
                if let fenceRange = cleaned.range(of: "```", options: .backwards) {
                    cleaned = String(cleaned[..<fenceRange.lowerBound])
                }
            }
        }
        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}"),
           firstBrace <= lastBrace {
            cleaned = String(cleaned[firstBrace...lastBrace])
        }

        guard let data = cleaned.data(using: .utf8) else {
            throw TranslateError.badResponse("词典 JSON 编码无效")
        }
        let dto = try JSONDecoder().decode(RawDTO.self, from: data)
        let definitions: [DictionaryEntry.Definition] = (dto.definitions ?? []).compactMap { def in
            let pos = (def.partOfSpeech ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let meanings = (def.meanings ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !meanings.isEmpty else { return nil }
            return DictionaryEntry.Definition(partOfSpeech: pos.isEmpty ? "释义" : pos, meanings: meanings)
        }
        guard !definitions.isEmpty else {
            throw TranslateError.badResponse("词典条目缺少有效释义")
        }

        let phrases: [DictionaryEntry.Phrase] = (dto.phrases ?? []).compactMap { item in
            let p = (item.phrase ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let m = (item.meaning ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !p.isEmpty, !m.isEmpty else { return nil }
            return DictionaryEntry.Phrase(phrase: p, meaning: m)
        }
        let examples: [DictionaryEntry.Example] = (dto.examples ?? []).compactMap { item in
            let s = (item.source ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let t = (item.translation ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, !t.isEmpty else { return nil }
            return DictionaryEntry.Example(source: s, translation: t)
        }
        let synonyms = (dto.synonyms ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let word = (dto.word ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let us = dto.phoneticUS?.trimmingCharacters(in: .whitespacesAndNewlines)
        let uk = dto.phoneticUK?.trimmingCharacters(in: .whitespacesAndNewlines)

        return DictionaryEntry(
            word: word.isEmpty ? fallbackWord : word,
            phoneticUS: us?.isEmpty == true ? nil : us,
            phoneticUK: uk?.isEmpty == true ? nil : uk,
            definitions: definitions,
            phrases: phrases,
            examples: examples,
            synonyms: synonyms,
            sourceLabel: "AI 词典"
        )
    }

    static func lookup(_ word: String,
                       target: TargetLanguage,
                       config: ProviderConfig,
                       session: URLSession = .shared) async throws -> DictionaryEntry {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CaptureError.providerUnavailable("无可用词典条目")
        }

        if !config.localOnly && OpenAICompatibleProvider(session: session).isConfigured(config) {
            let baseURL = config.openAIBaseURL.hasSuffix("/")
                ? String(config.openAIBaseURL.dropLast())
                : config.openAIBaseURL
            if let url = URL(string: baseURL + "/chat/completions"),
               !config.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    return try await lookupWithLLM(
                        trimmed,
                        target: target,
                        config: config,
                        url: url,
                        session: session
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    Log.warn("Dictionary LLM lookup failed, falling back to system dictionary: \(error.localizedDescription)")
                }
            }
        }

        if let system = systemDefinition(for: trimmed) {
            let rawLines = system
                .replacingOccurrences(of: " | ", with: "\n")
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let meanings = Array(rawLines.prefix(3))
            if !meanings.isEmpty {
                return DictionaryEntry(
                    word: trimmed,
                    phoneticUS: nil,
                    phoneticUK: nil,
                    definitions: [DictionaryEntry.Definition(partOfSpeech: "词典", meanings: meanings)],
                    phrases: [],
                    examples: [],
                    synonyms: [],
                    sourceLabel: "系统词典"
                )
            }
        }

        throw CaptureError.providerUnavailable("无可用词典条目")
    }

    private static func lookupWithLLM(_ word: String,
                                      target: TargetLanguage,
                                      config: ProviderConfig,
                                      url: URL,
                                      session: URLSession) async throws -> DictionaryEntry {
        let systemPrompt = """
        You are a concise bilingual dictionary. Look up the given word or short phrase and explain it in \(target.name) (\(target.localName)).
        Output ONLY a strict valid JSON object with no markdown fences and no extra commentary:
        {"word":"...","phoneticUS":"/…/","phoneticUK":"/…/","definitions":[{"partOfSpeech":"n.","meanings":["…"]}],"phrases":[{"phrase":"…","meaning":"…"}],"examples":[{"source":"…","translation":"…"}],"synonyms":["…"]}
        Keep up to 4 definitions, up to 3 common phrases, 1-2 short examples, and up to 5 synonyms. Use empty arrays [] if none apply.
        """
        var body: [String: Any] = [
            "model": config.openAIModel,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": word],
            ],
        ]
        if config.llmDisableThinking {
            body["thinking"] = ["type": "disabled"]
        }

        var attempt = 0
        while true {
            try Task.checkCancellation()
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            if !config.openAIKey.isEmpty {
                request.setValue("Bearer \(config.openAIKey)", forHTTPHeaderField: "Authorization")
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw TranslateError.badResponse("非 HTTP 响应")
            }
            let responseText = String(data: data, encoding: .utf8) ?? ""
            if http.statusCode == 400, attempt == 0, body["thinking"] != nil,
               responseText.localizedCaseInsensitiveContains("thinking") {
                body["thinking"] = nil
                attempt += 1
                continue
            }
            guard (200..<300).contains(http.statusCode) else {
                throw TranslateError.http(status: http.statusCode, body: responseText)
            }
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = object["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any],
                  let content = message["content"] as? String else {
                throw TranslateError.badResponse("词典返回内容无法解析")
            }
            return try parseJSON(content, fallbackWord: word)
        }
    }
}
