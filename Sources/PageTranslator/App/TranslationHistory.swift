import Foundation

struct TranslationHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let source: String
    let translation: String
    let targetLanguageName: String
    let origin: String
    let createdAt: Date

    init(id: UUID = UUID(),
         source: String,
         translation: String,
         targetLanguageName: String,
         origin: String,
         createdAt: Date = Date()) {
        self.id = id
        self.source = source
        self.translation = translation
        self.targetLanguageName = targetLanguageName
        self.origin = origin
        self.createdAt = createdAt
    }
}

/// Persists recent translation snippets locally for quick reuse in the workspace.
@MainActor
final class TranslationHistoryStore: ObservableObject {

    static let shared = TranslationHistoryStore()

    @Published private(set) var entries: [TranslationHistoryEntry] = []

    private let fileURL: URL
    private let limit: Int

    init(fileURL: URL? = nil, limit: Int = 50) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = support
                .appendingPathComponent("LingoOS", isDirectory: true)
                .appendingPathComponent("history-v1.json")
        }
        self.limit = limit
        load()
    }

    func record(source: String, translation: String, targetLanguageName: String, origin: String) {
        let src = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let dst = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty, !dst.isEmpty, src != dst else { return }
        if let first = entries.first,
           first.source == src,
           first.translation == dst,
           first.targetLanguageName == targetLanguageName {
            return
        }
        let entry = TranslationHistoryEntry(
            source: String(src.prefix(2000)),
            translation: String(dst.prefix(4000)),
            targetLanguageName: targetLanguageName,
            origin: origin
        )
        entries.insert(entry, at: 0)
        if entries.count > limit {
            entries = Array(entries.prefix(limit))
        }
        save()
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    func clear() {
        entries.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([TranslationHistoryEntry].self, from: data) else {
            entries = []
            return
        }
        entries = Array(decoded.prefix(limit))
    }

    private func save() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
