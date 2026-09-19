import Foundation

/// Splits a batch of blocks into request-sized chunks.
///
/// Translation APIs (and LLMs) degrade badly on very large payloads, so every backend declares
/// a maximum number of lines and characters per round-trip.
struct Chunker {

    struct Limits: Sendable {
        var maxLines: Int
        var maxChars: Int
        /// An individual block longer than this gets split further.
        var maxLineChars: Int

        static let apple = Limits(maxLines: 200, maxChars: 20_000, maxLineChars: 4_000)
        static let deepL = Limits(maxLines: 60, maxChars: 8_000, maxLineChars: 2_000)
        static let llm = Limits(maxLines: 30, maxChars: 4_000, maxLineChars: 2_000)
    }

    /// A slice of the original array. `indices` are positions in the input so results can be
    /// stitched back together in order.
    struct Chunk: Sendable {
        let indices: [Int]
        let texts: [String]
    }

    /// Splits oversized lines first, then groups the result into chunks.
    /// Returned chunks reference positions in the *post-split* array produced by `splitOversized`.
    static func splitOversized(_ texts: [String], limits: Limits) -> (texts: [String], mapping: [[Int]]) {
        var out: [String] = []
        // For each source block: which output lines it was split into.
        var groups: [[Int]] = Array(repeating: [], count: texts.count)

        for (sourceIndex, text) in texts.enumerated() {
            guard text.count > limits.maxLineChars else {
                out.append(text)
                groups[sourceIndex] = [out.count - 1]
                continue
            }
            for piece in splitLong(text, maxChars: limits.maxLineChars) {
                out.append(piece)
                groups[sourceIndex].append(out.count - 1)
            }
        }
        return (out, groups)
    }

    static func chunks(_ texts: [String], limits: Limits) -> [Chunk] {
        var result: [Chunk] = []
        var indices: [Int] = []
        var slice: [String] = []
        var chars = 0

        func flush() {
            guard !indices.isEmpty else { return }
            result.append(Chunk(indices: indices, texts: slice))
            indices = []
            slice = []
            chars = 0
        }

        for (i, text) in texts.enumerated() {
            if !indices.isEmpty,
               indices.count >= limits.maxLines || chars + text.count > limits.maxChars {
                flush()
            }
            indices.append(i)
            slice.append(text)
            chars += text.count
        }
        flush()
        return result
    }

    /// Sentence-aware splitting so we never cut mid-word.
    static func splitLong(_ text: String, maxChars: Int) -> [String] {
        guard text.count > maxChars else { return [text] }

        let sentences = text.components(separatedBy: CharacterSet(charactersIn: ".!?。！？；;\n"))
        var pieces: [String] = []
        var current = ""

        for sentence in sentences {
            let trimmed = sentence.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if current.isEmpty {
                current = trimmed
            } else if current.count + trimmed.count + 1 <= maxChars {
                current += " " + trimmed
            } else {
                pieces.append(current)
                current = trimmed
            }
            // A single "sentence" can still be enormous (e.g. CJK without punctuation).
            while current.count > maxChars {
                let cut = current.index(current.startIndex, offsetBy: maxChars)
                pieces.append(String(current[..<cut]))
                current = String(current[cut...])
            }
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces.isEmpty ? [String(text.prefix(maxChars))] : pieces
    }

    /// Re-joins translated pieces that belonged to the same source block.
    static func rejoin(translated: [String], mapping: [[Int]], separator: String = "") -> [String] {
        mapping.map { groupIndices in
            groupIndices.compactMap { i in (i >= 0 && i < translated.count) ? translated[i] : nil }
                        .joined(separator: separator)
        }
    }
}
