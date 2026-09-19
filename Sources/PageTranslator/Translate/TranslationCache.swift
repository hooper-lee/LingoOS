import Foundation
import CryptoKit

/// Bounded, persistent cache. Context includes provider, model, style and glossary.
actor TranslationCache {
    static let shared = TranslationCache()
    private var memory: [String: String] = [:]
    private let fileURL: URL
    private var epoch = 0
    init(directory: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let base = directory ?? support.appendingPathComponent("LingoOS")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("lingo-cache-v2.json")
        if directory == nil, !FileManager.default.fileExists(atPath: fileURL.path) {
            let legacy = support.appendingPathComponent("PageTranslator/lingo-cache-v2.json")
            if FileManager.default.fileExists(atPath: legacy.path) {
                try? FileManager.default.copyItem(at: legacy, to: fileURL)
            }
        }
        if let data = try? Data(contentsOf: fileURL),
           let value = try? JSONDecoder().decode([String: String].self, from: data) { memory = value }
    }
    private func key(source: String?, target: String, text: String, context: String) -> String {
        let data = (try? JSONEncoder().encode([source ?? "auto", target, context, text])) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    func translate(texts: [String], source: String?, target: String, context: String = "",
                   fetch: ([String]) async throws -> [String]) async throws -> [String] {
        let keys = texts.map { key(source: source, target: target, text: $0, context: context) }
        var unique: [String] = [], missKeys: [String] = [], seen = Set<String>()
        for (i, key) in keys.enumerated() where memory[key] == nil && seen.insert(key).inserted {
            unique.append(texts[i]); missKeys.append(key)
        }
        let before = epoch
        var resolved = memory
        if !unique.isEmpty {
            let fetched = try await fetch(unique)
            try Task.checkCancellation()
            guard fetched.count == unique.count else { throw TranslateError.badResponse("翻译条数不匹配，未写入缓存。") }
            for (key, value) in zip(missKeys, fetched) { resolved[key] = value }
            if epoch == before {
                for (key, value) in zip(missKeys, fetched) { memory[key] = value }
                if memory.count > 20000 { memory = Dictionary(uniqueKeysWithValues: Array(memory.prefix(15000))) }
                flushIfNeeded(force: true)
            }
        }
        return keys.map { resolved[$0] ?? "" }
    }
    func flushIfNeeded(force: Bool) {
        if let data = try? JSONEncoder().encode(memory) { try? data.write(to: fileURL, options: .atomic) }
    }
    var entryCount: Int { memory.count }
    func clear() { epoch += 1; memory.removeAll(); try? FileManager.default.removeItem(at: fileURL) }
}
