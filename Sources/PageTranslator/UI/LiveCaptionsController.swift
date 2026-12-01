import AppKit
import SwiftUI
import AVFoundation
import CoreMedia
import ScreenCaptureKit
import Speech

/// Live subtitles for meetings / videos / calls: microphone / system audio → on-device ASR → translation,
/// shown in a floating HUD bar that supports click-through or draggable positioning.
@MainActor
final class LiveCaptionsController: NSObject, ObservableObject, NSWindowDelegate {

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

    enum SummaryState: Equatable {
        case idle
        case waitingForTranslations
        case summarizing
        case ready
        case failed
    }

    enum AudioSource: String, CaseIterable, Identifiable {
        case microphone = "麦克风"
        case systemAudio = "系统声音"
        case both = "麦克风 + 系统声音"
        var id: String { rawValue }
        var needsMicrophone: Bool { self != .systemAudio }
        var needsSystemAudio: Bool { self != .microphone }
    }

    enum CaptionFontSize: String, CaseIterable, Identifiable {
        case small = "小"
        case medium = "中"
        case large = "大"
        var id: String { rawValue }
        var primarySize: CGFloat {
            switch self {
            case .small: return 15
            case .medium: return 18
            case .large: return 22
            }
        }
        var secondarySize: CGFloat {
            switch self {
            case .small: return 11.5
            case .medium: return 13
            case .large: return 15
            }
        }
    }

    typealias Translation = @MainActor (String, TargetLanguage, TargetLanguage) async throws -> String
    typealias Summarizer = @MainActor (String, TargetLanguage, @escaping OpenAICompatibleProvider.StreamDelta) async throws -> String

    @Published private(set) var lines: [Line] = []
    @Published private(set) var isRunning = false
    @Published var autoSummarizeOnStop: Bool {
        didSet { preferences?.set(autoSummarizeOnStop, forKey: "lingo.captions.autoSummarize") }
    }
    @Published var audioSource: AudioSource {
        didSet { preferences?.set(audioSource.rawValue, forKey: "lingo.captions.audioSource") }
    }
    @Published var captionFontSize: CaptionFontSize {
        didSet { preferences?.set(captionFontSize.rawValue, forKey: "lingo.captions.fontSize") }
    }
    @Published var captionDraggable: Bool {
        didSet {
            preferences?.set(captionDraggable, forKey: "lingo.captions.draggable")
            applyWindowInteraction()
        }
    }
    @Published private(set) var summaryState: SummaryState = .idle
    @Published private(set) var summaryText = ""
    @Published private(set) var summaryError: String?

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var window: NSWindow?
    private let audioSink = SpeechBufferSink()
    private var systemAudioCapture: CaptionSystemAudioCapture?
    private var isRepositioningWindow = false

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
    private let summarize: Summarizer
    private let timingScale: Double
    private var translationJobs: [UUID: Task<Void, Never>] = [:]
    private var translationTickets: [UUID: UUID] = [:]
    private var summaryTask: Task<Void, Never>?
    private var summaryTicket = UUID()

    init(preferences: UserDefaults? = .standard, target: TargetLanguage? = nil,
         timingScale: Double = 1, autoSummarize: Bool? = nil,
         translation: Translation? = nil, summarizer: Summarizer? = nil) {
        self.preferences = preferences
        self.sourceLocale = preferences?.string(forKey: "lingo.captions.sourceLocale") ?? "en-US"
        self.targetLanguageCode = target?.code ?? preferences?.string(forKey: "lingo.captions.targetLanguage")
            ?? AppSettings.shared.targetLanguageCode
        self.autoSummarizeOnStop = autoSummarize
            ?? (preferences?.object(forKey: "lingo.captions.autoSummarize") as? Bool ?? true)
        self.audioSource = preferences?.string(forKey: "lingo.captions.audioSource")
            .flatMap(AudioSource.init(rawValue:)) ?? .microphone
        self.captionFontSize = preferences?.string(forKey: "lingo.captions.fontSize")
            .flatMap(CaptionFontSize.init(rawValue:)) ?? .medium
        self.captionDraggable = preferences?.object(forKey: "lingo.captions.draggable") as? Bool ?? false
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
        self.summarize = summarizer ?? { text, language, onDelta in
            try await OpenAICompatibleProvider().summarize(
                text,
                into: language,
                config: AppSettings.shared.providerConfig,
                onDelta: onDelta
            )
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
        if isRunning {
            switch audioSource {
            case .microphone: return "正在聆听麦克风"
            case .systemAudio: return "正在聆听系统声音"
            case .both: return "正在聆听麦克风与系统声音"
            }
        }
        return issue?.title ?? "准备好，开始聆听"
    }

    var actionTitle: String {
        if isStarting { return "取消启动" }
        if isRunning { return "停止字幕" }
        return issue == nil ? "开启实时字幕" : "重试"
    }

    var summaryInputText: String {
        lines.enumerated().compactMap { index, line in
            let src = line.source.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !src.isEmpty else { return nil }
            if line.showsTranslation {
                return "[\(index + 1)] \(src)\n译文：\(line.translation)"
            }
            return "[\(index + 1)] \(src)"
        }.joined(separator: "\n\n")
    }

    func toggle() { (isRunning || isStarting) ? stop() : start() }

    func start() {
        guard !isRunning, !isStarting else { return }
        summaryTask?.cancel()
        summaryTask = nil
        summaryTicket = UUID()
        summaryError = nil
        if summaryState == .waitingForTranslations || summaryState == .summarizing || summaryState == .failed {
            summaryState = summaryText.isEmpty ? .idle : .ready
        }
        isStarting = true; issue = nil
        let token = UUID(); generation = token
        let sourceMode = audioSource
        Task {
            if sourceMode.needsMicrophone {
                let microphone = await AVCaptureDevice.requestAccess(for: .audio)
                guard generation == token else { return }
                guard microphone else {
                    fail(LiveCaptionsIssue(kind: AVCaptureDevice.authorizationStatus(for: .audio) == .restricted
                                          ? .restricted : .microphonePermission))
                    return
                }
            }
            if sourceMode.needsSystemAudio {
                guard Permissions.screenRecordingGranted else {
                    Permissions.requestScreenRecording()
                    fail(LiveCaptionsIssue(kind: .screenRecordingPermission))
                    return
                }
            }
            let speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard generation == token else { return }
            guard speech == .authorized else {
                fail(LiveCaptionsIssue(kind: speech == .restricted ? .restricted : .speechPermission))
                return
            }
            await begin(token: token, sourceMode: sourceMode)
        }
    }

    private func begin(token: UUID, sourceMode: AudioSource) async {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: sourceLocale)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            fail(LiveCaptionsIssue(kind: .languageUnavailable)); return
        }
        self.recognizer = recognizer
        let normalize = sourceMode == .both
        let sink = audioSink

        if sourceMode.needsMicrophone {
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                fail(LiveCaptionsIssue(kind: .noMicrophone)); return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                sink.append(pcmBuffer: buffer, normalize: normalize)
            }
            tapInstalled = true
            engine.prepare()
            do {
                try engine.start()
            } catch {
                fail(LiveCaptionsIssue(kind: .noMicrophone, details: error.localizedDescription))
                return
            }
        }

        if sourceMode.needsSystemAudio {
            let capture = CaptionSystemAudioCapture(
                onAudio: { sampleBuffer in
                    sink.append(sampleBuffer: sampleBuffer, normalize: normalize)
                },
                onStopWithError: { [weak self] error in
                    Task { @MainActor [weak self] in
                        guard let self, self.isRunning, self.generation == token else { return }
                        self.fail(LiveCaptionsIssue(kind: .interrupted, details: error.localizedDescription))
                    }
                }
            )
            do {
                try await capture.start()
                guard generation == token else {
                    capture.stop()
                    return
                }
                self.systemAudioCapture = capture
            } catch {
                capture.stop()
                if sourceMode.needsMicrophone {
                    if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
                    engine.stop()
                }
                fail(LiveCaptionsIssue(kind: .screenRecordingPermission, details: error.localizedDescription))
                return
            }
        }

        isStarting = false; isRunning = true
        beginRecognition()
        showWindow()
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
        systemAudioCapture?.stop()
        systemAudioCapture = nil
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
        if flushPending && autoSummarizeOnStop && !lines.isEmpty {
            summarizeTranscript(waitForPendingTranslations: true)
        }
    }

    func fail(_ issue: LiveCaptionsIssue) {
        stop(flushPending: false)
        self.issue = issue
    }

    func clearHistory() {
        guard !isRunning, !isStarting else { return }
        for id in Array(translationJobs.keys) { cancelTranslation(id) }
        summaryTask?.cancel()
        summaryTask = nil
        summaryTicket = UUID()
        summaryState = .idle
        summaryText = ""
        summaryError = nil
        transcript = CaptionTranscript()
        lines = []
    }

    func summarizeTranscript(waitForPendingTranslations: Bool = false) {
        let hasContent = lines.contains { !$0.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard hasContent else { return }
        summaryTask?.cancel()
        let ticket = UUID()
        summaryTicket = ticket
        summaryError = nil
        summaryState = (waitForPendingTranslations && !translationJobs.isEmpty) ? .waitingForTranslations : .summarizing
        let summarizer = self.summarize
        let target = TargetLanguage.find(AppSettings.shared.summaryLanguageCode) ?? AppSettings.shared.targetLanguage
        summaryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if waitForPendingTranslations && !self.translationJobs.isEmpty {
                let deadline = Date().addingTimeInterval(max(2.0, 8.0 * self.timingScale))
                while !self.translationJobs.isEmpty && Date() < deadline {
                    if Task.isCancelled || self.summaryTicket != ticket { return }
                    try? await Task.sleep(nanoseconds: UInt64(max(5_000_000, 40_000_000 * self.timingScale)))
                }
            }
            guard self.summaryTicket == ticket, !Task.isCancelled else { return }
            let input = self.summaryInputText
            guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.summaryState = .idle
                return
            }
            self.summaryText = ""
            self.summaryState = .summarizing
            do {
                let result = try await summarizer(input, target) { [weak self] delta in
                    guard let self, self.summaryTicket == ticket, !self.lines.isEmpty else { return }
                    self.summaryText += delta
                }
                guard self.summaryTicket == ticket, !Task.isCancelled, !self.lines.isEmpty else { return }
                let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw TranslateError.badResponse("总结返回为空")
                }
                self.summaryText = trimmed
                self.summaryState = .ready
            } catch is CancellationError {
                return
            } catch {
                guard self.summaryTicket == ticket, !Task.isCancelled else { return }
                self.summaryError = error.localizedDescription
                self.summaryState = .failed
            }
        }
    }

    func cancelSummary() {
        summaryTicket = UUID()
        summaryTask?.cancel()
        summaryTask = nil
        summaryError = nil
        summaryState = summaryText.isEmpty ? .idle : .ready
    }

    func resetWindowPosition() {
        preferences?.removeObject(forKey: "lingo.captions.originX")
        preferences?.removeObject(forKey: "lingo.captions.originY")
        guard let window else { return }
        let frame = defaultWindowFrame()
        isRepositioningWindow = true
        window.setFrameOrigin(frame.origin)
        isRepositioningWindow = false
    }

    private func defaultWindowFrame() -> NSRect {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        return NSRect(x: visible.midX - 410, y: visible.minY + 24, width: 820, height: 260)
    }

    private func applyWindowInteraction() {
        window?.ignoresMouseEvents = !captionDraggable
        window?.isMovableByWindowBackground = captionDraggable
    }

    private func showWindow() {
        if window == nil {
            var frame = defaultWindowFrame()
            if let x = preferences?.object(forKey: "lingo.captions.originX") as? Double,
               let y = preferences?.object(forKey: "lingo.captions.originY") as? Double {
                let saved = NSPoint(x: x, y: y)
                let candidate = NSRect(origin: saved, size: frame.size)
                if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(candidate) }) {
                    frame.origin = saved
                }
            }
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.level = .floating
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: CaptionsBarView(controller: self))
            self.window = window
            applyWindowInteraction()
        }
        window?.orderFrontRegardless()
    }

    nonisolated func windowDidMove(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard !isRepositioningWindow, let window else { return }
            preferences?.set(Double(window.frame.origin.x), forKey: "lingo.captions.originX")
            preferences?.set(Double(window.frame.origin.y), forKey: "lingo.captions.originY")
        }
    }
}

struct CaptionsBarView: View {
    @ObservedObject var controller: LiveCaptionsController
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            hudCard
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(controller.captionDraggable)
    }

    private var hudCard: some View {
        let visibleLines = Array(controller.lines.suffix(2))
        let primaryFontSize = controller.captionFontSize.primarySize
        let secondaryFontSize = controller.captionFontSize.secondarySize
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(controller.isRunning ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                Text(controller.sameLanguage
                     ? "\(controller.sourceLanguage.name) · 原文字幕"
                     : "\(controller.sourceLanguage.name) → \(controller.targetLanguage.name)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.70))
                if controller.audioSource != .microphone {
                    Text("· \(controller.audioSource.rawValue)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.50))
                }
                Spacer()
                if controller.captionDraggable {
                    Label("可拖动", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.55))
                } else {
                    Text("LingoOS 实时字幕")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
            }

            if visibleLines.isEmpty {
                Text(controller.audioSource == .systemAudio
                     ? "正在监听系统声音，播放音频后将实时显示字幕…"
                     : "正在聆听声音，开口或播放音频后将实时显示字幕…")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(visibleLines.enumerated()), id: \.element.id) { index, line in
                    if index > 0 {
                        Rectangle()
                            .fill(Color.white.opacity(0.12))
                            .frame(height: 1)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(line.showsTranslation ? line.translation : line.source)
                            .font(.system(size: primaryFontSize, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineSpacing(4)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if line.showsTranslation {
                            Text(line.source)
                                .font(.system(size: secondaryFontSize))
                                .foregroundStyle(Color.white.opacity(0.78))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if line.state != .sourceOnly && !line.status.isEmpty {
                            Text(line.status)
                                .font(.system(size: max(11, secondaryFontSize - 1)))
                                .foregroundStyle(Color.white.opacity(0.68))
                                .lineLimit(1)
                        }
                    }
                    .opacity(visibleLines.count == 2 && index == 0 ? 0.74 : 1.0)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(white: 0.08, opacity: 0.84))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        .opacity(max(0.5, min(1.0, settings.panelOpacity)))
        .environment(\.colorScheme, .dark)
    }
}

/// ScreenCaptureKit system-audio stream feeding Speech recognition.
private final class CaptionSystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let onAudio: @Sendable (CMSampleBuffer) -> Void
    private let onStopWithError: @Sendable (Error) -> Void
    private let queue = DispatchQueue(label: "com.hooper.LingoOS.captionSystemAudio")
    private var stream: SCStream?

    init(onAudio: @escaping @Sendable (CMSampleBuffer) -> Void,
         onStopWithError: @escaping @Sendable (Error) -> Void) {
        self.onAudio = onAudio
        self.onStopWithError = onStopWithError
    }

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw CaptureError.providerUnavailable("未检测到可用显示器，无法开启系统音频采集。")
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 16000
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() {
        let current = stream
        stream = nil
        guard let current else { return }
        Task { try? await current.stopCapture() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .audio, sampleBuffer.isValid, CMSampleBufferDataIsReady(sampleBuffer) else { return }
        onAudio(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStopWithError(error)
    }
}

/// The realtime audio callback must not race the main actor when recognition restarts.
private final class SpeechBufferSink: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private var converterInputDescription: AudioStreamBasicDescription?

    func set(_ value: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock(); defer { lock.unlock() }
        request = value
        converter = nil
        converterInputDescription = nil
    }

    func append(pcmBuffer: AVAudioPCMBuffer, normalize: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard let request else { return }
        if !normalize {
            request.append(pcmBuffer)
            return
        }
        if let converted = convert(pcmBuffer: pcmBuffer) {
            request.append(converted)
        }
    }

    func append(sampleBuffer: CMSampleBuffer, normalize: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard let request else { return }
        if !normalize {
            request.appendAudioSampleBuffer(sampleBuffer)
            return
        }
        if let pcm = makePCMBuffer(from: sampleBuffer), let converted = convert(pcmBuffer: pcm) {
            request.append(converted)
        }
    }

    private func convert(pcmBuffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let inputFormat = pcmBuffer.format
        if inputFormat.sampleRate == targetFormat.sampleRate &&
            inputFormat.channelCount == targetFormat.channelCount &&
            inputFormat.commonFormat == targetFormat.commonFormat &&
            inputFormat.isInterleaved == targetFormat.isInterleaved {
            return pcmBuffer
        }
        var asbd = inputFormat.streamDescription.pointee
        if converter == nil || memcmp(&converterInputDescription, &asbd, MemoryLayout<AudioStreamBasicDescription>.size) != 0 {
            converter = AVAudioConverter(from: inputFormat, to: targetFormat)
            converterInputDescription = asbd
        }
        guard let converter else { return nil }
        let ratio = targetFormat.sampleRate / max(1, inputFormat.sampleRate)
        let capacity = AVAudioFrameCount(max(1, ceil(Double(pcmBuffer.frameLength) * ratio)))
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return pcmBuffer
        }
        guard error == nil, output.frameLength > 0 else { return nil }
        return output
    }

    private func makePCMBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let desc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(desc),
              let format = AVAudioFormat(streamDescription: asbdPtr) else { return nil }
        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0,
              let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return nil }
        pcmBuffer.frameLength = frameCount
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: pcmBuffer.mutableAudioBufferList
        )
        guard status == noErr else { return nil }
        return pcmBuffer
    }
}
