import Foundation

enum CaptionRegression {
    @MainActor static func run() async throws {
        var transcript = CaptionTranscript()
        transcript.beginTask(languageCode: "en")
        let hypotheses = ["I", "I am", "I am interested", "I am interested in", "I am interested in the project."]
        var identity: UUID?
        for text in hypotheses {
            transcript.update(text)
            try expect(transcript.utterances.count == 1, "Word updates created separate subtitle rows")
            if let identity { try expect(transcript.utterances[0].id == identity, "Draft row moved") }
            identity = transcript.utterances[0].id
            try expect(transcript.utterances[0].text == text, "Lost sentence context")
        }
        transcript.update("I am interested in your project. Can we discuss it tomorrow?")
        try expect(transcript.utterances.count == 2, "Complete sentences did not split")
        try expect(transcript.utterances[0].id == identity, "ASR correction duplicated the sentence")
        transcript.update("I am interested in your project and would like to discuss it tomorrow.")
        try expect(transcript.utterances.count == 1, "Revised punctuation left an obsolete subtitle")
        transcript.beginTask(languageCode: "en")
        transcript.update("I am interested in your project and would like to discuss it tomorrow.")
        try expect(transcript.utterances.count == 2, "Repeated real utterance was incorrectly deduplicated")

        var continued = CaptionTranscript()
        continued.beginTask(languageCode: "en")
        continued.update("I am")
        let continuedID = continued.utterances[0].id
        continued.beginTask(languageCode: "en")
        continued.update("interested in this project.")
        try expect(continued.utterances.count == 1 && continued.utterances[0].id == continuedID,
                   "Recognizer renewal split an unfinished sentence")
        try expect(continued.utterances[0].text == "I am interested in this project.", "Task carry lost context")
        continued.finishSession()
        continued.beginTask(languageCode: "zh-Hans")
        continued.update("我们明天")
        continued.beginTask(languageCode: "zh-Hans")
        continued.update("一起讨论这个项目。")
        try expect(continued.utterances.last?.text == "我们明天一起讨论这个项目。", "Chinese task carry inserted spaces")
        let chunks = CaptionTranscript.sentences(String(repeating: "这是连续的长句识别结果", count: 80), languageCode: "zh-Hans")
        try expect(chunks.count > 1 && chunks.allSatisfy { $0.count <= 240 }, "Unpunctuated speech was not bounded")
        try expect(CaptionTranscript.translationDelay(for: "I am", complete: false) > 2,
                   "Short fragments are still translated after brief hesitation")

        let backend = CaptionTranslationFixture()
        let controller = LiveCaptionsController(preferences: nil, target: TargetLanguage.find("zh-Hans")!, timingScale: 0.02,
            autoSummarize: false,
            translation: { text, source, target in try await backend.translate(text, source: source, target: target) })
        defer { controller.stop(flushPending: false); backend.cancelPending() }
        controller.sourceLocale = "en-US"
        controller.prepareTranscriptTask()
        for text in hypotheses.dropLast() {
            controller.receiveTranscript(text)
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        try expect(backend.calls.isEmpty, "Partial words triggered translation requests")
        controller.receiveTranscript(hypotheses.last!)
        try await backend.waitForCalls(1)
        try expect(backend.calls[0].text == hypotheses.last!, "Backend received a suffix instead of a sentence")
        try expect(backend.calls[0].source.code == "en", "ASR source language was not forwarded")
        controller.receiveTranscript("I am interested in your project.")
        try await backend.waitForCalls(2)
        backend.resolve(1, "我对你的项目感兴趣。")
        try await Task.sleep(nanoseconds: 10_000_000)
        backend.resolve(0, "过期的翻译")
        try await Task.sleep(nanoseconds: 10_000_000)
        try expect(controller.lines.count == 1 && controller.lines[0].translation == "我对你的项目感兴趣。",
                   "An older translation overwrote revised recognition")
        controller.targetLanguageCode = "fr"
        try await backend.waitForCalls(3)
        controller.targetLanguageCode = "en"
        backend.resolve(2, "Traduction périmée")
        try await Task.sleep(nanoseconds: 10_000_000)
        try expect(controller.lines[0].state == .sourceOnly && controller.lines[0].translation.isEmpty,
                   "Same-language subtitles kept duplicate or stale translations")
        try expect(controller.lines[0].recordText == controller.lines[0].source, "Copy duplicated same-language content")
        try expect(backend.calls.count == 3, "Same-language mode called the translation backend")

        controller.targetLanguageCode = "zh-Hans"
        try await backend.waitForCalls(4)
        controller.clearHistory()
        backend.resolve(3, "不应恢复已清空的字幕")
        try await Task.sleep(nanoseconds: 10_000_000)
        try expect(controller.lines.isEmpty, "Late translation restored cleared history")
        controller.prepareTranscriptTask()
        controller.receiveTranscript("Save this")
        controller.stop()
        try await backend.waitForCalls(5)
        try expect(backend.calls[4].text == "Save this", "Stop discarded the last unfinished phrase")
        backend.resolve(4, "保存这个")
        try await Task.sleep(nanoseconds: 10_000_000)
        try expect(controller.lines.last?.translation == "保存这个", "Stop did not finish the pending subtitle")

        try await runSummaryRegression()
    }

    @MainActor private static func runSummaryRegression() async throws {
        let translator = CaptionTranslationFixture()
        let summarizer = CaptionSummaryFixture()
        let controller = LiveCaptionsController(
            preferences: nil,
            target: TargetLanguage.find("zh-Hans")!,
            timingScale: 0.02,
            autoSummarize: true,
            translation: { text, source, target in try await translator.translate(text, source: source, target: target) },
            summarizer: { text, target, onDelta in try await summarizer.summarize(text, target: target, onDelta: onDelta) }
        )
        defer {
            controller.stop(flushPending: false)
            translator.cancelPending()
            summarizer.cancelPending()
        }

        controller.sourceLocale = "en-US"
        controller.prepareTranscriptTask()
        controller.receiveTranscript("We need to review the inventory change details.")
        try await translator.waitForCalls(1)
        translator.resolve(0, "我们需要核对库存变动明细。")
        try await Task.sleep(nanoseconds: 10_000_000)

        controller.receiveTranscript("We need to review the inventory change details. Please send the report today")
        controller.stop()
        try expect(controller.summaryState == .waitingForTranslations || controller.summaryState == .summarizing,
                   "Stop with autoSummarize did not enter summary flow")
        try await translator.waitForCalls(2)
        try expect(summarizer.calls.isEmpty, "Summarizer fired before pending final translation completed")
        translator.resolve(1, "请今天发送报告。")
        try await summarizer.waitForCalls(1)
        try expect(summarizer.calls[0].text.contains("请今天发送报告。"), "Summary input omitted final flushed translation")
        summarizer.resolve(0, "一句话概括: 需核对库存变动明细并在今天发送报告。")
        try await Task.sleep(nanoseconds: 10_000_000)
        try expect(controller.summaryState == .ready && controller.summaryText.contains("库存变动明细"),
                   "Caption summary did not reach ready state")

        controller.summarizeTranscript()
        try await summarizer.waitForCalls(2)
        controller.clearHistory()
        try expect(controller.summaryState == .idle && controller.summaryText.isEmpty, "clearHistory did not reset summary")
        summarizer.resolve(1, "不应恢复的旧总结")
        try await Task.sleep(nanoseconds: 10_000_000)
        try expect(controller.summaryState == .idle && controller.summaryText.isEmpty, "Late summary restored cleared state")

        controller.prepareTranscriptTask()
        controller.receiveTranscript("Draft line before failure")
        controller.fail(LiveCaptionsIssue(kind: .noSpeech))
        try await Task.sleep(nanoseconds: 15_000_000)
        try expect(summarizer.calls.count == 2, "fail() must not trigger auto-summarization")
    }

    private static func expect(_ value: Bool, _ message: String) throws {
        if !value { throw NSError(domain: "CaptionRegression", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
}

@MainActor private final class CaptionTranslationFixture {
    struct Call {
        let text: String
        let source: TargetLanguage
        let target: TargetLanguage
    }
    var calls: [Call] = []
    private var pending: [Int: CheckedContinuation<String, Error>] = [:]

    func translate(_ text: String, source: TargetLanguage, target: TargetLanguage) async throws -> String {
        let index = calls.count
        calls.append(Call(text: text, source: source, target: target))
        // Deliberately ignore cancellation to verify that production tickets reject late results.
        return try await withCheckedThrowingContinuation { pending[index] = $0 }
    }

    func waitForCalls(_ count: Int) async throws {
        for _ in 0..<100 {
            if calls.count >= count { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw NSError(domain: "CaptionRegression", code: 2, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for subtitle translation \(count)"])
    }
    func resolve(_ index: Int, _ value: String) { pending.removeValue(forKey: index)?.resume(returning: value) }
    func cancelPending() {
        let continuations = pending.values
        pending = [:]
        for continuation in continuations { continuation.resume(throwing: CancellationError()) }
    }
}

@MainActor private final class CaptionSummaryFixture {
    struct Call {
        let text: String
        let target: TargetLanguage
        let onDelta: OpenAICompatibleProvider.StreamDelta
    }
    var calls: [Call] = []
    private var pending: [Int: CheckedContinuation<String, Error>] = [:]

    func summarize(_ text: String, target: TargetLanguage, onDelta: @escaping OpenAICompatibleProvider.StreamDelta) async throws -> String {
        let index = calls.count
        calls.append(Call(text: text, target: target, onDelta: onDelta))
        return try await withCheckedThrowingContinuation { pending[index] = $0 }
    }

    func waitForCalls(_ count: Int) async throws {
        for _ in 0..<100 {
            if calls.count >= count { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw NSError(domain: "CaptionRegression", code: 3, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for caption summary \(count)"])
    }

    func resolve(_ index: Int, _ value: String) {
        if index < calls.count { calls[index].onDelta(value) }
        pending.removeValue(forKey: index)?.resume(returning: value)
    }
    func cancelPending() {
        let continuations = pending.values
        pending = [:]
        for continuation in continuations { continuation.resume(throwing: CancellationError()) }
    }
}
