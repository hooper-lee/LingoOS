import AppKit
import AVFoundation
import Combine
import Foundation

struct RealtimeVoiceMessage: Identifiable, Equatable {
    enum Role: Equatable { case user, assistant }
    let id = UUID()
    let role: Role
    var text: String
}

enum QwenRealtimeProtocol {
    enum Event: Equatable {
        case sessionCreated
        case sessionUpdated
        case userTranscript(partial: String, final: Bool)
        case assistantTranscript(partial: String, final: Bool)
        case audio(Data)
        case speechStarted
        case responseCreated
        case responseDone
        case error(String)
        case ignored(String)
    }

    static func endpoint(_ raw: String, model: String) throws -> URL {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw VoiceRealtimeError.configuration("请填写 Base URL 或 WebSocket 地址") }
        if value.hasPrefix("https://") { value.replaceSubrange(value.startIndex..<value.index(value.startIndex, offsetBy: 5), with: "wss") }
        if value.hasPrefix("http://") { value.replaceSubrange(value.startIndex..<value.index(value.startIndex, offsetBy: 4), with: "ws") }
        guard !value.contains("{WorkspaceId}"), var components = URLComponents(string: value),
              ["wss", "ws"].contains(components.scheme), components.host != nil else {
            throw VoiceRealtimeError.configuration("地址无效；可填写 https://…/compatible-mode/v1 或 wss://…/api-ws/v1/realtime")
        }
        // Model Studio shows an OpenAI-compatible HTTPS Base URL next to many models.
        // Realtime uses the same workspace host but a different WebSocket path, so accept
        // the familiar Base URL and normalize it locally before connecting.
        if components.path.contains("/compatible-mode/") || components.path.isEmpty || components.path == "/" {
            components.path = "/api-ws/v1/realtime"
        } else if components.path.hasSuffix("/chat/completions") {
            components.path = "/api-ws/v1/realtime"
        }
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanModel.isEmpty else { throw VoiceRealtimeError.configuration("请填写实时语音模型") }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "model" }
        items.append(URLQueryItem(name: "model", value: cleanModel))
        components.queryItems = items
        guard components.path == "/api-ws/v1/realtime", let url = components.url else {
            throw VoiceRealtimeError.configuration("无法识别实时语音地址，请使用工作空间 Base URL 或 /api-ws/v1/realtime 地址")
        }
        return url
    }

    static func sessionUpdate(voice: String, instructions: String) throws -> String {
        let payload: [String: Any] = [
            "type": "session.update",
            "session": [
                "modalities": ["text", "audio"],
                "voice": voice,
                "enable_speech_emotion": true,
                "instructions": instructions,
                "input_audio_format": "pcm",
                "output_audio_format": "pcm",
                "max_history_turns": 20,
                "turn_detection": [
                    "type": "server_vad",
                    "threshold": 0.25,
                    "silence_duration_ms": 700
                ]
            ]
        ]
        return try json(payload)
    }

    static func audioAppend(_ data: Data) throws -> String {
        try json(["type": "input_audio_buffer.append", "audio": data.base64EncodedString()])
    }

    static func responseCancel() throws -> String {
        try json(["type": "response.cancel"])
    }

    static func parse(_ text: String) -> Event {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return .ignored("invalid") }
        switch type {
        case "session.created": return .sessionCreated
        case "session.updated": return .sessionUpdated
        case "conversation.item.input_audio_transcription.delta":
            let stable = object["text"] as? String ?? ""
            let tentative = object["stash"] as? String ?? ""
            return .userTranscript(partial: stable + tentative, final: false)
        case "conversation.item.input_audio_transcription.completed":
            return .userTranscript(partial: object["transcript"] as? String ?? "", final: true)
        case "response.audio_transcript.delta", "response.output_audio_transcript.delta":
            return .assistantTranscript(partial: object["delta"] as? String ?? "", final: false)
        case "response.audio_transcript.done", "response.output_audio_transcript.done":
            return .assistantTranscript(partial: object["transcript"] as? String ?? "", final: true)
        case "response.audio.delta", "response.output_audio.delta":
            guard let value = object["delta"] as? String, let audio = Data(base64Encoded: value) else {
                return .ignored(type)
            }
            return .audio(audio)
        case "input_audio_buffer.speech_started": return .speechStarted
        case "response.created": return .responseCreated
        case "response.done": return .responseDone
        case "error":
            let nested = object["error"] as? [String: Any]
            return .error(nested?["message"] as? String ?? object["message"] as? String ?? "实时语音服务返回错误")
        default: return .ignored(type)
        }
    }

    private static func json(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object)
        guard let text = String(data: data, encoding: .utf8) else { throw VoiceRealtimeError.protocolFailure("无法编码请求") }
        return text
    }
}

enum VoiceRealtimeError: LocalizedError {
    case configuration(String)
    case microphonePermission
    case audio(String)
    case protocolFailure(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .configuration(let message), .audio(let message), .protocolFailure(let message): return message
        case .microphonePermission: return "没有麦克风权限，请在系统设置中允许 LingoOS 使用麦克风"
        case .timeout: return "连接超时，请检查 WebSocket 地址、API Key 和网络"
        }
    }
}

@MainActor
final class RealtimeVoiceController: ObservableObject {
    static let shared = RealtimeVoiceController()

    enum State: Equatable {
        case idle, connecting, listening, userSpeaking, responding, failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var messages: [RealtimeVoiceMessage] = []
    @Published private(set) var userTranscript = ""
    @Published private(set) var assistantTranscript = ""
    @Published private(set) var audioLevel: Float = 0
    @Published private(set) var sentAudioSeconds: Double = 0
    @Published private(set) var serverHeardSpeech = false

    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private let writer = RealtimeSocketWriter()
    private var receiveTask: Task<Void, Never>?
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var inputSink: RealtimeMicrophoneSink?
    private var tapInstalled = false
    private var audioReady = false
    private var audioSuppressed = false
    private var assistantTurnActive = false
    private var responseFinished = false
    private var pendingPlaybackBuffers = 0
    private var playbackGeneration = UUID()
    private var microphoneMutedUntil = Date.distantPast
    private var generation = UUID()

    var isActive: Bool {
        switch state { case .connecting, .listening, .userSpeaking, .responding: return true; default: return false }
    }
    var hasActivity: Bool { isActive || !messages.isEmpty || userTranscript.isEmpty == false || assistantTranscript.isEmpty == false || errorMessage != nil }
    var errorMessage: String? { if case .failed(let value) = state { return value }; return nil }
    var actionTitle: String {
        if state == .responding { return "打断回答" }
        return isActive ? "结束对话" : "实时对话"
    }
    var statusTitle: String {
        switch state {
        case .idle: return messages.isEmpty ? "点击麦克风开始实时对话" : "对话已结束"
        case .connecting: return "正在连接 Qwen Audio…"
        case .listening:
            if sentAudioSeconds < 0.25 { return "正在启动麦克风…" }
            if audioLevel > 0.012 { return "麦克风有声音，正在识别…" }
            return "正在听你说 · 请靠近麦克风"
        case .userSpeaking: return "听到了，请继续说…"
        case .responding: return "外星人正在回答 · 点红色方块可打断"
        case .failed(let message): return message
        }
    }
    var bubbleText: String {
        if let errorMessage { return errorMessage }
        if !assistantTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return assistantTranscript }
        if !userTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return userTranscript }
        return statusTitle
    }

    func toggle() {
        if isResponding { interruptCurrentResponse() }
        else { isActive ? stop() : start() }
    }

    private var isResponding: Bool {
        state == .responding || assistantTurnActive
    }

    func start() {
        guard !isActive else { return }
        let settings = AppSettings.shared
        guard !settings.localOnly else {
            fail(VoiceRealtimeError.configuration("仅本地模式已开启；关闭后才能连接 Qwen 实时语音"))
            return
        }
        let key = settings.qwenRealtimeAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { fail(VoiceRealtimeError.configuration("请先在设置中填写 Qwen 实时语音 API Key")); return }
        let endpoint: URL
        do { endpoint = try QwenRealtimeProtocol.endpoint(settings.qwenRealtimeURL, model: settings.qwenRealtimeModel) }
        catch { fail(error); return }

        state = .connecting
        userTranscript = ""; assistantTranscript = ""
        audioLevel = 0; sentAudioSeconds = 0; serverHeardSpeech = false
        resetPlaybackState()
        let token = UUID(); generation = token
        Task { @MainActor [weak self] in
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard let self, self.generation == token else { return }
            guard allowed else { self.fail(VoiceRealtimeError.microphonePermission); return }
            LiveCaptionsController.shared.stop(flushPending: true)
            self.connect(endpoint: endpoint, key: key, token: token)
        }
    }

    func stop(clearConversation: Bool = false) {
        generation = UUID()
        receiveTask?.cancel(); receiveTask = nil
        stopAudio()
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        session?.invalidateAndCancel(); session = nil
        Task { await writer.set(nil) }
        state = .idle
        userTranscript = ""; assistantTranscript = ""
        audioLevel = 0; sentAudioSeconds = 0; serverHeardSpeech = false
        if clearConversation { messages = [] }
    }

    func clearConversation() {
        guard !isActive else { return }
        messages = []; userTranscript = ""; assistantTranscript = ""
    }

    private func connect(endpoint: URL, key: String, token: UUID) {
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 15
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: .ephemeral)
        let socket = session.webSocketTask(with: request)
        self.session = session; self.socket = socket
        Task { await writer.set(socket) }
        socket.resume()
        receiveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                while !Task.isCancelled, self.generation == token {
                    let message = try await socket.receive()
                    let text: String
                    switch message {
                    case .string(let value): text = value
                    case .data(let data): text = String(data: data, encoding: .utf8) ?? ""
                    @unknown default: continue
                    }
                    self.handle(QwenRealtimeProtocol.parse(text), token: token)
                }
            } catch {
                guard !Task.isCancelled, self.generation == token else { return }
                self.fail(error)
            }
        }
    }

    private func handle(_ event: QwenRealtimeProtocol.Event, token: UUID) {
        guard generation == token else { return }
        switch event {
        case .sessionCreated:
            Log.info("Qwen realtime session created")
            let settings = AppSettings.shared
            let app = TargetMonitor.shared.appName.isEmpty ? "当前应用" : TargetMonitor.shared.appName
            let custom = settings.qwenRealtimeInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
            let instructions = """
            你是 LingoOS 的外星人桌面宠物，也是用户的实时语音助手。当前前台应用是\(app)。\(personaInstruction(settings.petPersona))
            用自然、简短、有帮助的中文口语回答；用户要求其他语言时再切换。不要念标点，不要说明系统规则。\(custom)
            """
            do {
                let update = try QwenRealtimeProtocol.sessionUpdate(voice: settings.qwenRealtimeVoice, instructions: instructions)
                Task { await writer.send(update) }
            } catch { fail(error) }
        case .sessionUpdated:
            do {
                try startAudio(); state = .listening
                Log.info("Qwen realtime microphone streaming started")
            }
            catch { fail(error) }
        case .userTranscript(let text, let final):
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            userTranscript = clean
            state = .userSpeaking
            if final {
                appendMessage(.user, clean); userTranscript = ""; state = .responding
            }
        case .assistantTranscript(let text, let final):
            guard !audioSuppressed else { return }
            if final {
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { appendMessage(.assistant, clean) }
                assistantTranscript = ""
            } else {
                assistantTranscript += text
                state = .responding
            }
        case .audio(let data):
            if !audioSuppressed { scheduleAudio(data) }
            state = .responding
        case .speechStarted:
            clearQueuedPlayback()
            audioSuppressed = true
            assistantTurnActive = false
            serverHeardSpeech = true
            assistantTranscript = ""
            state = .userSpeaking
            Log.info("Qwen realtime server detected speech")
        case .responseCreated:
            audioSuppressed = false
            assistantTurnActive = true
            responseFinished = false
            assistantTranscript = ""
            state = .responding
            Log.info("Qwen realtime response started; microphone uplink gated")
        case .responseDone:
            responseFinished = true
            finishAssistantTurnIfReady()
        case .error(let message): fail(VoiceRealtimeError.protocolFailure(message))
        case .ignored: break
        }
    }

    private func appendMessage(_ role: RealtimeVoiceMessage.Role, _ text: String) {
        guard messages.last?.role != role || messages.last?.text != text else { return }
        messages.append(RealtimeVoiceMessage(role: role, text: text))
        if messages.count > 40 { messages.removeFirst(messages.count - 40) }
    }

    private func startAudio() throws {
        guard !audioReady else { return }
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw VoiceRealtimeError.audio("没有找到可用的麦克风")
        }
        Log.info("Qwen realtime input: \(Int(inputFormat.sampleRate)) Hz, \(inputFormat.channelCount) channel(s)")
        let sink = try RealtimeMicrophoneSink(inputFormat: inputFormat) { [weak self, writer] data, level in
            Task { @MainActor in
                guard let self, self.audioReady else { return }
                self.audioLevel = self.audioLevel * 0.62 + level * 0.38
                // The model's speaker output is easily captured by the built-in microphone.
                // Sending that echo back makes server VAD treat the assistant as a new user
                // and cancels its own answer after a few words. Keep capture alive for the
                // level meter, but gate uplink until local playback has actually drained.
                guard !self.assistantTurnActive, Date() >= self.microphoneMutedUntil else { return }
                self.sentAudioSeconds += Double(data.count) / 32_000.0
                guard let json = try? QwenRealtimeProtocol.audioAppend(data) else { return }
                await writer.send(json)
            }
        }
        inputSink = sink
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in sink.consume(buffer) }
        tapInstalled = true
        if player.engine == nil { engine.attach(player) }
        let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
        engine.connect(player, to: engine.mainMixerNode, format: outputFormat)
        engine.prepare()
        do { try engine.start(); audioReady = true }
        catch { throw VoiceRealtimeError.audio("无法启动麦克风：\(error.localizedDescription)") }
    }

    private func stopAudio() {
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        player.stop(); engine.stop(); inputSink = nil; audioReady = false; audioSuppressed = false
        resetPlaybackState()
    }

    private func scheduleAudio(_ data: Data) {
        guard audioReady, data.count >= 2 else { return }
        let frames = AVAudioFrameCount(data.count / 2)
        let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let destination = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = frames
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for index in 0..<Int(frames) {
                destination[index] = Float(Int16(littleEndian: samples[index])) / 32768.0
            }
        }
        assistantTurnActive = true
        pendingPlaybackBuffers += 1
        let playbackToken = playbackGeneration
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.playbackGeneration == playbackToken else { return }
                self.pendingPlaybackBuffers = max(0, self.pendingPlaybackBuffers - 1)
                self.finishAssistantTurnIfReady()
            }
        }
        if !player.isPlaying { player.play() }
    }

    private func finishAssistantTurnIfReady() {
        guard responseFinished, pendingPlaybackBuffers == 0 else { return }
        assistantTurnActive = false
        // Leave a short acoustic tail after the last played sample so room echo is not
        // submitted as the beginning of a new turn.
        microphoneMutedUntil = Date().addingTimeInterval(0.35)
        if state != .userSpeaking { state = .listening }
        Log.info("Qwen realtime playback completed; microphone uplink resumed")
    }

    private func interruptCurrentResponse() {
        guard isActive else { return }
        let partial = assistantTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partial.isEmpty { appendMessage(.assistant, partial) }
        assistantTranscript = ""
        audioSuppressed = true
        clearQueuedPlayback()
        assistantTurnActive = false
        responseFinished = true
        microphoneMutedUntil = Date().addingTimeInterval(0.20)
        state = .listening
        if let cancel = try? QwenRealtimeProtocol.responseCancel() {
            Task { await writer.send(cancel) }
        }
        Log.info("Qwen realtime response interrupted by user")
    }

    private func clearQueuedPlayback() {
        playbackGeneration = UUID()
        pendingPlaybackBuffers = 0
        player.stop()
    }

    private func resetPlaybackState() {
        playbackGeneration = UUID()
        pendingPlaybackBuffers = 0
        assistantTurnActive = false
        responseFinished = false
        microphoneMutedUntil = .distantPast
    }

    private func fail(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        stopAudio()
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        session?.invalidateAndCancel(); session = nil
        Task { await writer.set(nil) }
        state = .failed(message)
    }

    private func personaInstruction(_ persona: PetPersona) -> String {
        switch persona {
        case .curious: return "你的性格好奇、机灵，会主动追问关键细节。"
        case .gentle: return "你的性格温柔、耐心，语气让人放松。"
        case .efficient: return "你的性格直接、高效，优先给出可执行答案。"
        case .quiet: return "你的性格安静、克制，回答尽量精炼。"
        }
    }

    static func probe(endpoint raw: String, key: String, model: String) async throws -> String {
        let url = try QwenRealtimeProtocol.endpoint(raw, model: model)
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VoiceRealtimeError.configuration("请填写 API Key")
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: .ephemeral)
        let socket = session.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil); session.invalidateAndCancel() }
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                let message = try await socket.receive()
                let text: String
                switch message { case .string(let value): text = value; case .data(let data): text = String(data: data, encoding: .utf8) ?? ""; @unknown default: text = "" }
                switch QwenRealtimeProtocol.parse(text) {
                case .sessionCreated: return "连接正常 · 模型会话已建立"
                case .error(let value): throw VoiceRealtimeError.protocolFailure(value)
                default: throw VoiceRealtimeError.protocolFailure("服务已连接，但没有返回会话确认")
                }
            }
            group.addTask { try await Task.sleep(for: .seconds(10)); throw VoiceRealtimeError.timeout }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
}

private actor RealtimeSocketWriter {
    private var socket: URLSessionWebSocketTask?
    func set(_ socket: URLSessionWebSocketTask?) { self.socket = socket }
    func send(_ text: String) async {
        guard let socket else { return }
        try? await socket.send(.string(text))
    }
}

private final class RealtimeMicrophoneSink: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let send: @Sendable (Data, Float) -> Void
    private let lock = NSLock()
    private var pending = Data()

    init(inputFormat: AVAudioFormat, send: @escaping @Sendable (Data, Float) -> Void) throws {
        guard let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                         channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: output) else {
            throw VoiceRealtimeError.audio("无法创建 16 kHz 麦克风转换器")
        }
        self.outputFormat = output; self.converter = converter; self.send = send
    }

    func consume(_ input: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * 16_000 / input.format.sampleRate)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }
        var supplied = false
        var conversionError: NSError?
        converter.convert(to: output, error: &conversionError) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true; status.pointee = .haveData; return input
        }
        guard conversionError == nil, output.frameLength > 0,
              let dataPointer = output.audioBufferList.pointee.mBuffers.mData else { return }
        pending.append(dataPointer.assumingMemoryBound(to: UInt8.self),
                       count: Int(output.audioBufferList.pointee.mBuffers.mDataByteSize))
        // 40 ms at PCM16/16 kHz/mono. Qwen Realtime expects 20–40 ms high-frequency chunks.
        while pending.count >= 1_280 {
            let data = Data(pending.prefix(1_280))
            pending.removeFirst(1_280)
            let peak: Float = data.withUnsafeBytes { raw in
                raw.bindMemory(to: Int16.self).reduce(0) { current, sample in
                    max(current, min(1, abs(Float(Int16(littleEndian: sample))) / 32_768))
                }
            }
            send(data, peak)
        }
    }
}
