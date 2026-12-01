import AppKit
import Speech

/// Exercises Apple's local recognizer and the configured translator with a public, generated file.
/// Does not start a microphone, play audio, change permissions, or read a user recording.
enum CaptionAudioCheck {
    static func runCLI() {
        _ = NSApplication.shared
        var done = false
        var failure: String?
        Task { @MainActor in
            do { try await run() }
            catch { failure = error.localizedDescription }
            done = true
        }
        let deadline = Date().addingTimeInterval(100)
        while !done && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        if !done { failure = "Caption audio check timed out" }
        if let failure { print("FAIL: " + failure); exit(1) }
        exit(0)
    }

    @MainActor private static func run() async throws {
        let path = "/tmp/LingoOS-caption-check.aiff"
        guard FileManager.default.fileExists(atPath: path), SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw checkError("Public audio fixture or local English speech recognition is unavailable")
        }
        var requests: [String] = []
        let controller = LiveCaptionsController(preferences: nil, target: TargetLanguage.find("zh-Hans")!,
            autoSummarize: false,
            translation: { text, source, target in
                requests.append(text)
                let settings = AppSettings.shared
                let result = try await TranslateRouter.translate(texts: [text], source: source, target: target,
                    preferred: settings.providerID, fallbackToApple: settings.fallbackToApple, config: settings.providerConfig)
                guard let output = result.texts.first else { throw checkError("Translation returned no result") }
                return output
            })
        controller.sourceLocale = "en-US"
        controller.prepareTranscriptTask()
        let request = SFSpeechURLRecognitionRequest(url: URL(fileURLWithPath: path))
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        var finished = false
        var recognitionError: Error?
        let task = recognizer.recognitionTask(with: request) { result, error in
            Task { @MainActor in
                guard !finished else { return }
                if let result {
                    controller.receiveTranscript(result.bestTranscription.formattedString)
                    if result.isFinal { finished = true }
                }
                if let error, !finished { recognitionError = error; finished = true }
            }
        }
        defer { task.cancel(); controller.stop(flushPending: false) }
        let speechDeadline = Date().addingTimeInterval(35)
        while !finished && Date() < speechDeadline { try await Task.sleep(nanoseconds: 25_000_000) }
        if let recognitionError { throw recognitionError }
        guard finished else { throw checkError("Local recognition timed out") }
        controller.stop()
        let translationDeadline = Date().addingTimeInterval(55)
        while controller.lines.contains(where: { $0.state == .recognizing || $0.state == .translating }), Date() < translationDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let combined = controller.lines.map(\.source).joined(separator: " ").lowercased()
        guard combined.contains("project"), combined.contains("tomorrow"), (1...3).contains(controller.lines.count),
              controller.lines.allSatisfy({ $0.source.split(whereSeparator: { $0.isWhitespace }).count >= 4 }) else {
            throw checkError("The public sample was not preserved as complete phrases")
        }
        guard !requests.isEmpty, controller.lines.allSatisfy({ $0.state == .translated && $0.showsTranslation }) else {
            throw checkError("Sentence translation did not finish successfully")
        }
        print("PASS: Apple on-device audio recognition → \(controller.lines.count) complete caption sentences → configured engine Chinese translations; \(requests.count) sentence requests; no microphone recording")
    }

    private static func checkError(_ message: String) -> NSError {
        NSError(domain: "CaptionAudioCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
