import Foundation
import NaturalLanguage

/// Speech callbacks contain a revisable, cumulative hypothesis, not a stream of new words.
/// Keep sentence identities while replacing that hypothesis, including across ASR task renewals.
struct CaptionTranscript {
    struct Utterance: Identifiable, Equatable {
        let id: UUID
        var text: String
        let languageCode: String
        var complete: Bool
    }

    private var archived: [Utterance] = []
    private var active: [Utterance] = []
    private var carry = ""
    private var languageCode = "en"

    var utterances: [Utterance] { Array((archived + active).suffix(200)) }

    mutating func beginTask(languageCode: String) {
        // An ASR task ending does not necessarily mean the speaker finished a sentence.
        if let last = active.last, !last.complete, last.languageCode == languageCode {
            archived.append(contentsOf: active.dropLast())
            carry = last.text
            active = [last]
        } else {
            archived.append(contentsOf: active)
            carry = ""
            active = []
        }
        archived = Array(archived.suffix(200))
        self.languageCode = languageCode
    }

    mutating func update(_ hypothesis: String) {
        let text = Self.join(carry, hypothesis.trimmingCharacters(in: .whitespacesAndNewlines), languageCode: languageCode)
        let pieces = Self.sentences(text, languageCode: languageCode)
        active = pieces.enumerated().map { index, piece in
            Utterance(id: index < active.count ? active[index].id : UUID(), text: piece,
                      languageCode: languageCode, complete: Self.endsSentence(piece) || index < pieces.count - 1)
        }
    }

    mutating func finishSession() {
        archived = Array((archived + active).suffix(200))
        active = []
        carry = ""
    }

    static func join(_ left: String, _ right: String, languageCode: String) -> String {
        guard !left.isEmpty else { return right }
        guard !right.isEmpty else { return left }
        return left + (["zh-Hans", "zh-Hant", "zh", "ja"].contains(languageCode) ? "" : " ") + right
    }

    static func endsSentence(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'”’」』）)")))
        return trimmed.last.map { ".!?。！？".contains($0) } ?? false
    }

    static func translationDelay(for text: String, complete: Bool) -> Double {
        let words = text.split(whereSeparator: { $0.isWhitespace }).count
        let cjkCount = text.unicodeScalars.filter {
            (0x3400...0x9FFF).contains($0.value) || (0x3040...0x30FF).contains($0.value)
        }.count
        // Brief hesitations between individual words should not trigger word-by-word calls.
        // Short, intentional answers still get a translation after a longer pause.
        guard words >= 4 || cjkCount >= 8 else { return 2.4 }
        return complete ? 0.45 : 1.0
    }

    static func sentences(_ text: String, languageCode: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.setLanguage(NLLanguage(rawValue: languageCode.hasPrefix("zh") ? "zh-Hans" : languageCode))
        tokenizer.string = text
        var sentences: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { sentences.append(sentence) }
            return true
        }
        if sentences.isEmpty { sentences = [text] }
        // Bound long unpunctuated speech without cutting it into tiny ASR deltas.
        return sentences.flatMap { sentence -> [String] in
            var remaining = sentence
            var chunks: [String] = []
            while remaining.count > 240 {
                let limit = remaining.index(remaining.startIndex, offsetBy: 240)
                let prefix = remaining[..<limit]
                let boundary = prefix.lastIndex { $0.isWhitespace || ",，;；、".contains($0) }
                let split = boundary.flatMap { remaining.distance(from: remaining.startIndex, to: $0) >= 120 ? remaining.index(after: $0) : nil } ?? limit
                chunks.append(String(remaining[..<split]).trimmingCharacters(in: .whitespacesAndNewlines))
                remaining = String(remaining[split...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !remaining.isEmpty { chunks.append(remaining) }
            return chunks
        }
    }
}
