import AppKit
import SwiftUI
import AVFoundation
import Speech

/// Live subtitles for meetings / videos / calls: microphone → on-device ASR → translation,
/// shown in a click-through bar at the bottom of the screen.
///
/// This version uses microphone input. A system-audio adapter can be added separately.
@MainActor
final class LiveCaptionsController: NSObject, ObservableObject {

    static let shared = LiveCaptionsController()

    struct Line: Identifiable, Equatable {
        enum State: Equatable { case recognizing, translating, translated, sourceOnly, failed, paused }
        let id: UUID
        var source: String
        var sourceLanguage: TargetLanguage
        var targetLanguage: TargetLanguage
        var complete: Bool
        var translation: String = ""
        var state: State = .recognizing

        var showsTranslation: Bool { !translation.isEmpty && translation != source }
        var recordText: String { showsTranslation ? source + "\n" + translation : source }
        var status: String {
            switch state {
            case .recognizing: return "正在识别，停顿后整句翻译…"
            case .translating: return "正在翻译整句…"
            case .translated: return ""
            case .sourceOnly: return "原文字幕"
            case .failed: return "翻译暂未完成"
            case .paused: return "已保留原文"
            }
        }
    }

    typealias Translation = @MainActor (String, TargetLanguage, TargetLanguage) async throws -> String

    @Published private(set) var lines: [Line] = []
    @Published private(set) var isRunning = false

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var window: NSWindow?
    private let audioSink = SpeechBufferSink()

    @Published var sourceLocale: String {
        didSet { preferences?.set(sourceLocale, forKey: "lingo.captions.sourceLocale") }
    }
    @Published var targetLanguageCode: String {
        didSet {
            preferences?.set(targetLanguageCode, forKey: "lingo.captions.targetLanguage")
            if oldValue != targetLanguageCode { refreshLatestTranslation() }
        }
    }
    @Published private(set) var issue: LiveCaptionsIssue?
    @Published private(set) var isStarting = false
    private var tapInstalled = false
    private var generation = UUID()
    private var transcript = CaptionTranscript()
    private let preferences: UserDefaults?
    private let translate: Translation
    private let timingScale: Double
    private var translationJobs: [UUID: Task<Void, Never>] = [:]
    private var translationTickets: [UUID: UUID] = [:]

    init(preferences: UserDefaults? = .standard, target: TargetLanguage? = nil,
         timingScale: Double = 1, translation: Translation? = nil) {
        self.preferences = preferences
        self.sourceLocale = preferences?.string(forKey: "lingo.captions.sourceLocale") ?? "en-US"
        self.targetLanguageCode = target?.code ?? preferences?.string(forKey: "lingo.captions.targetLanguage")
            ?? AppSettings.shared.targetLanguageCode
        self.timingScale = timingScale
        self.translate = translation ?? { text, source, target in
            let settings = AppSettings.shared
            let result = try await TranslateRouter.translate(texts: [text], source: source, target: target,
                preferred: settings.providerID, fallbackToApple: settings.fallbackToApple, config: settings.providerConfig)
            guard let output = result.texts.first, !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TranslateError.allProvidersFailed(["字幕翻译返回空内容"])
            }
            return output
        }
        super.init()
    }

    var sourceLanguage: TargetLanguage { Self.language(for: sourceLocale) }
    var targetLanguage: TargetLanguage { TargetLanguage.find(targetLanguageCode) ?? TargetLanguage.catalog[0] }
    var sameLanguage: Bool { sourceLanguage.code == targetLanguage.code }

    static func language(for locale: String) -> TargetLanguage {
        let code = locale.hasPrefix("zh") ? (locale.contains("Hant") || locale.contains("TW") ? "zh-Hant" : "zh-Hans")
            : String(locale.split(separator: "-").first ?? "en")
        return TargetLanguage.find(code) ?? TargetLanguage.find("en")!
    }

    var statusTitle: String {
        if isStarting { return "正在准备语音识别…" }
        if isRunning { return "正在聆听麦克风" }
        return issue?.title ?? "准备好，开始聆听"
    }

    var actionTitle: String {
        if isStarting { return "取消启动" }
        if isRunning { return "停止字幕" }
        return issue == nil ? "开启实时字幕" : "重试"
    }

    func toggle() { (isRunning || isStarting) ? stop() : start() }

    func start() {
        guard !isRunning, !isStarting else { return }
        isStarting = true; issue = nil
        let token = UUID(); generation = token
        Task {
            let microphone = await AVCaptureDevice.requestAccess(for: .audio)
            guard generation == token else { return }
            guard microphone else {
                fail(LiveCaptionsIssue(kind: AVCaptureDevice.authorizationStatus(for: .audio) == .restricted
                                      ? .restricted : .microphonePermission))
                return
            }
            let speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard generation == token else { return }
            guard speech == .authorized else {
                fail(LiveCaptionsIssue(kind: speech == .restricted ? .restricted : .speechPermission))
                return
            }
            begin()
        }
    }

    private func begin() {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: sourceLocale)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            fail(LiveCaptionsIssue(kind: .languageUnavailable)); return
        }
        self.recognizer = recognizer
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail(LiveCaptionsIssue(kind: .noMicrophone)); return
        }
        let sink = audioSink
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            sink.append(buffer)
        }
        tapInstalled = true
        engine.prepare()
        do {
            try engine.start()
            isStarting = false; isRunning = true
            beginRecognition()
            showWindow()
        } catch { fail(LiveCaptionsIssue(kind: .noMicrophone, details: error.localizedDescription)) }
    }

    private func beginRecognition() {
        guard isRunning, let recognizer else { return }
        prepareTranscriptTask()
        let token = UUID(); generation = token
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        self.request = request
        audioSink.set(request)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning, self.generation == token else { return }
                if let result {
                    self.receiveTranscript(result.bestTranscription.formattedString)
                }
                if let error {
                    self.fail(LiveCaptionsIssue.recognition(error))
                } else if result?.isFinal == true {
                    self.request?.endAudio()
                    self.beginRecognition()
                }
            }
        }
    }

    /// Shared by microphone callbacks and deterministic/file-audio integration checks.
    func prepareTranscriptTask() { transcript.beginTask(languageCode: sourceLanguage.code) }

    func receiveTranscript(_ hypothesis: String) {
        transcript.update(hypothesis)
        let existing = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0) })
        var changed: [UUID] = []
        let updated = transcript.utterances.map { utterance -> Line in
            if let previous = existing[utterance.id], previous.source == utterance.text,
               previous.complete == utterance.complete { return previous }
            changed.append(utterance.id)
            return Line(id: utterance.id, source: utterance.text,
                        sourceLanguage: Self.language(for: utterance.languageCode), targetLanguage: targetLanguage,
                        complete: utterance.complete)
        }
        let retained = Set(updated.map(\.id))
        for id in Array(translationJobs.keys) where !retained.contains(id) { cancelTranslation(id) }
        lines = updated
        for id in changed { scheduleTranslation(id) }
    }

    private func cancelTranslation(_ id: UUID) {
        translationTickets.removeValue(forKey: id)
        translationJobs.removeValue(forKey: id)?.cancel()
    }

    private func scheduleTranslation(_ id: UUID, immediately: Bool = false) {
        cancelTranslation(id)
        guard let index = lines.firstIndex(where: { $0.id == id }) else { return }
        let snapshot = lines[index]
        lines[index].translation = ""
        if snapshot.sourceLanguage.code == snapshot.targetLanguage.code {
            lines[index].state = .sourceOnly
            return
        }
        lines[index].state = immediately ? .translating : .recognizing
        let delay = immediately ? 0 : CaptionTranscript.translationDelay(for: snapshot.source, complete: snapshot.complete) * timingScale
        let ticket = UUID()
        translationTickets[id] = ticket
        translationJobs[id] = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
                guard let self, self.translationTickets[id] == ticket, !Task.isCancelled,
                      let index = self.lines.firstIndex(where: { $0.id == id }) else { return }
                self.lines[index].state = .translating
                let output = try await self.translate(snapshot.source, snapshot.sourceLanguage, snapshot.targetLanguage)
                // Cancellation alone is insufficient: a backend may still deliver an older result.
                guard self.translationTickets[id] == ticket, !Task.isCancelled,
                      let index = self.lines.firstIndex(where: { $0.id == id }),
                      self.lines[index].source == snapshot.source,
                      self.lines[index].targetLanguage == snapshot.targetLanguage else { return }
                self.lines[index].translation = output.trimmingCharacters(in: .whitespacesAndNewlines)
                self.lines[index].state = self.lines[index].translation.isEmpty ? .failed : .translated
                self.translationTickets.removeValue(forKey: id)
                self.translationJobs.removeValue(forKey: id)
            } catch {
                guard let self, self.translationTickets[id] == ticket, !Task.isCancelled else { return }
                if let index = self.lines.firstIndex(where: { $0.id == id }) { self.lines[index].state = .failed }
                self.translationTickets.removeValue(forKey: id)
                self.translationJobs.removeValue(forKey: id)
            }
        }
    }

    private func refreshLatestTranslation() {
        guard let index = lines.indices.last else { return }
        lines[index].targetLanguage = targetLanguage
        scheduleTranslation(lines[index].id)
    }

    func retryTranslation(_ id: UUID) { scheduleTranslation(id, immediately: true) }

    func stop(flushPending: Bool = true) {
        isRunning = false; isStarting = false; generation = UUID()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        engine.stop()
        task?.cancel()
        audioSink.set(nil)
        request?.endAudio()
        task = nil
        request = nil
        transcript.finishSession()
        if flushPending {
            for line in lines where line.state == .recognizing { scheduleTranslation(line.id, immediately: true) }
        } else {
            for id in Array(translationJobs.keys) { cancelTranslation(id) }
            for index in lines.indices where lines[index].state == .recognizing || lines[index].state == .translating {
                lines[index].state = .paused
            }
        }
        window?.orderOut(nil)
        window = nil
    }

    func fail(_ issue: LiveCaptionsIssue) {
        stop(flushPending: false)
        self.issue = issue
    }

    func clearHistory() {
        guard !isRunning, !isStarting else { return }
        for id in Array(translationJobs.keys) { cancelTranslation(id) }
        transcript = CaptionTranscript()
        lines = []
    }

    private func showWindow() {
        if window == nil {
            let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
                ?? NSScreen.main
            let visible = screen?.visibleFrame ?? .zero
            let frame = NSRect(x: visible.midX - 380, y: visible.minY + 40, width: 760, height: 180)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.level = .floating
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.contentView = NSHostingController(rootView: CaptionsBarView(controller: self)).view
            self.window = window
        }
        window?.orderFrontRegardless()
    }
}

struct CaptionsBarView: View {
    @ObservedObject var controller: LiveCaptionsController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(controller.lines.suffix(2)) { line in
                VStack(alignment: .leading, spacing: 3) {
                    Text(line.showsTranslation ? line.translation : line.source)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if line.showsTranslation {
                        Text(line.source)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    } else if line.state != .sourceOnly && !line.status.isEmpty {
                        Text(line.status).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.62)))
        .allowsHitTesting(false)
    }
}

/// The realtime audio callback must not race the main actor when recognition restarts.
private final class SpeechBufferSink: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    func set(_ value: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock(); defer { lock.unlock() }; request = value
    }
    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }; request?.append(buffer)
    }
}
