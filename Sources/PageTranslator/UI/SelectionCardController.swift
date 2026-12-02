import AppKit
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import ImageIO

/// Results appear only after an explicit action in the selection toolbar.
/// Never opens the main window, never steals focus.
@MainActor
final class SelectionCardController: NSObject, NSWindowDelegate {

    static let shared = SelectionCardController()

    private var panel: NSPanel?
    private var activeModel: SelectionCardModel?
    private var embedded = false
    private var translationTask: Task<Void, Never>?
    private var explainTask: Task<Void, Never>?
    private var conversationTask: Task<Void, Never>?
    private var dictionaryTask: Task<Void, Never>?
    private var compareTask: Task<Void, Never>?
    private var doubleCopyTask: Task<Void, Never>?
    private var statusToken: UUID?
    private var writeSession: (any SelectionWritingSession)?
    private let speaker = AVSpeechSynthesizer()

    /// Both the hotkey and capsule enter the lightweight action bar.
    func showForSelection() { SelectionToolbarController.shared.showForSelection() }

    func translateFromDoubleCopy() {
        let settings = AppSettings.shared
        guard settings.doubleCmdCTranslateEnabled,
              let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.bundleIdentifier != Bundle.main.bundleIdentifier else { return }

        doubleCopyTask?.cancel()
        doubleCopyTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            let raw = NSPasteboard.general.string(forType: .string) ?? ""
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 12_000 else { return }

            SelectionToolbarController.shared.hide()
            if let axSnapshot = SelectionSnapshot.capture(from: frontApp),
               axSnapshot.text.trimmingCharacters(in: .whitespacesAndNewlines) == text {
                perform(snapshot: axSnapshot, action: .translate)
                return
            }
            let appName = frontApp.localizedName ?? "剪贴板"
            let snapshot = SelectionSnapshot(
                text: text,
                appID: frontApp.processIdentifier,
                appName: appName,
                canWrite: false,
                writeSession: nil,
                bounds: nil,
                targetDescription: "\(appName) · 双击 ⌘C"
            )
            perform(snapshot: snapshot, action: .translate)
        }
    }

    func translateText(_ rawText: String, sourceLabel: String = "剪贴板") {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 12_000 else { return }
        SelectionToolbarController.shared.hide()
        let snapshot = SelectionSnapshot(
            text: text,
            appID: 0,
            appName: sourceLabel,
            canWrite: false,
            writeSession: nil,
            bounds: nil,
            targetDescription: sourceLabel
        )
        perform(snapshot: snapshot, action: .translate)
    }

    func perform(snapshot: SelectionSnapshot, action: SelectionAction, isHover: Bool = false) {
        guard action != .copy, activeModel?.writing != true else { return }
        guard ![SelectionAction.polish, .replace].contains(action) || snapshot.canWrite else { return }
        translationTask?.cancel(); explainTask?.cancel(); conversationTask?.cancel()
        dictionaryTask?.cancel(); compareTask?.cancel()
        QuickActionStatus.shared.cancel(statusToken)
        let card = SelectionCardModel(source: snapshot.text, operation: action, canWrite: snapshot.canWrite)
        card.targetLanguageCode = AppSettings.shared.targetLanguageCode
        card.targetDescription = snapshot.targetDescription
        card.readOnlyNote = snapshot.readOnlyNote
        card.insertionTitle = snapshot.writeSession?.insertionTitle ?? "插入到选区后"
        card.isHover = isHover
        activeModel = card; writeSession = snapshot.writeSession
        let token = QuickActionStatus.shared.begin(action.resultLabel)
        statusToken = token
        card.state = .loading
        panel?.orderOut(nil)
        embedded = OfficeReadingController.shared.presentResult(card, snapshot: snapshot)
        if !embedded {
            let panel = ensurePanel()
            (panel.contentViewController as? NSHostingController<AnyView>)?.rootView = AnyView(SelectionCardView(model: card).id(ObjectIdentifier(card)))
            positionNearCursor(panel, isHover: isHover)
            panel.orderFrontRegardless()
        }
        let generation = card.generation
        translationTask = Task { await execute(card: card, token: token, generation: generation) }
    }

    func performCustom(snapshot: SelectionSnapshot, customAction: CustomSelectionAction) {
        guard activeModel?.writing != true else { return }
        translationTask?.cancel(); explainTask?.cancel(); conversationTask?.cancel()
        dictionaryTask?.cancel(); compareTask?.cancel()
        QuickActionStatus.shared.cancel(statusToken)
        let card = SelectionCardModel(source: snapshot.text, operation: .explain, canWrite: false)
        card.customActionTitle = customAction.title
        card.customActionIcon = customAction.icon
        card.customActionPrompt = customAction.prompt
        card.targetLanguageCode = AppSettings.shared.targetLanguageCode
        card.targetDescription = snapshot.targetDescription
        card.state = .loading
        activeModel = card; writeSession = nil; embedded = false
        let token = QuickActionStatus.shared.begin(customAction.title)
        statusToken = token
        let panel = ensurePanel()
        (panel.contentViewController as? NSHostingController<AnyView>)?.rootView = AnyView(SelectionCardView(model: card).id(ObjectIdentifier(card)))
        positionNearCursor(panel, isHover: false)
        panel.orderFrontRegardless()
        let generation = card.generation
        translationTask = Task { await executeCustom(card: card, prompt: customAction.prompt, token: token, generation: generation) }
    }

    /// Adopt a summary that another capture flow has already generated. This keeps every
    /// summary on the same conversation, image upload and screenshot continuation path.
    func prepareCompletedSummary(source: String, answer: String, description: String) -> SelectionCardModel {
        translationTask?.cancel(); explainTask?.cancel(); conversationTask?.cancel()
        QuickActionStatus.shared.cancel(statusToken)
        panel?.orderOut(nil)
        let card = SelectionCardModel(source: source, operation: .summarize, canWrite: false)
        card.isPageSummary = true
        card.targetDescription = description
        card.translation = answer
        card.state = .done
        activeModel = card; writeSession = nil; embedded = false
        return card
    }

    func showPreparedSummary(_ card: SelectionCardModel, atScreenEdge: Bool = true) {
        guard activeModel === card else { return }
        card.isPinned = false
        let panel = ensurePanel()
        (panel.contentViewController as? NSHostingController<AnyView>)?.rootView = AnyView(SelectionCardView(model: card).id(ObjectIdentifier(card)))
        if atScreenEdge {
            let visible: NSRect
            if let qRect = AccessibilityCapture.frontWindowRect(), qRect.width > 40, qRect.height > 40 {
                let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 0
                let center = NSPoint(x: qRect.midX, y: primaryMaxY - qRect.midY)
                visible = NSScreen.screens.first(where: { NSMouseInRect(center, $0.frame, false) })?.visibleFrame
                    ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            } else {
                let mouse = NSEvent.mouseLocation
                visible = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })?.visibleFrame
                    ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            }
            let size = NSSize(width: min(460, visible.width - 24), height: min(620, visible.height - 64))
            let origin = NSPoint(
                x: max(visible.minX + 12, visible.maxX - size.width - 18),
                y: max(visible.minY + 18, visible.maxY - size.height - 138)
            )
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
        } else {
            positionNearCursor(panel, isHover: false)
        }
        panel.orderFrontRegardless()
    }

    private func executeCustom(card: SelectionCardModel, prompt: String, token: UUID, generation: UUID) async {
        let settings = AppSettings.shared
        let config = settings.providerConfig
        do {
            guard card.source.count <= 12_000 else {
                throw CaptureError.providerUnavailable("这段选区较长，请缩小到 12000 字以内再进行 AI 操作。")
            }
            let provider = OpenAICompatibleProvider()
            let output = try await provider.aiAction(prompt, text: card.source, question: nil, config: config) { [weak self, weak card] delta in
                guard let self, let card, self.activeModel === card, card.generation == generation else { return }
                card.translation += delta
            }
            guard !Task.isCancelled, activeModel === card, card.generation == generation else { return }
            card.translation = output
            card.state = .done
            QuickActionStatus.shared.finish(token, result: output) { [weak self, weak card] in
                guard let self, let card, self.activeModel === card, card.generation == generation else { return }
                self.showActiveResult()
            }
        } catch {
            guard !Task.isCancelled, activeModel === card, card.generation == generation else { return }
            card.error = error.localizedDescription
            card.state = .failed
            QuickActionStatus.shared.fail(token, message: error.localizedDescription)
        }
    }

    private func execute(card: SelectionCardModel, token: UUID, generation: UUID) async {
        let settings = AppSettings.shared
        let config = settings.providerConfig
        let target = TargetLanguage.find(card.targetLanguageCode) ?? settings.targetLanguage

        if card.operation == .translate && !embedded {
            if settings.autoDictionaryMode && DictionaryLookup.isLookupCandidate(card.source) {
                startDictionaryLookup(card: card, target: target, config: config, generation: generation)
            }
            if settings.multiEngineCompareEnabled {
                card.showMultiEngine = true
                runMultiEngineCompare(card: card)
            }
        }

        do {
            let output: String
            switch card.operation {
            case .translate, .replace:
                output = try await TranslateRouter.translate(texts: [card.source], source: settings.sourceLanguage,
                    target: target, preferred: settings.providerID,
                    fallbackToApple: settings.fallbackToApple, config: config).texts.first ?? ""
            case .explain, .summarize, .polish:
                guard card.source.count <= 12_000 else { throw CaptureError.providerUnavailable("这段选区较长，请缩小到 12000 字以内再进行 AI 操作。") }
                let provider = OpenAICompatibleProvider()
                let onDelta: OpenAICompatibleProvider.StreamDelta = { [weak self, weak card] delta in
                    guard let self, let card, self.activeModel === card, card.generation == generation else { return }
                    card.translation += delta
                }
                if card.operation == .summarize {
                    let language = embedded ? target : (TargetLanguage.find(settings.summaryLanguageCode) ?? settings.targetLanguage)
                    output = try await provider.summarize(card.source, into: language, config: config, onDelta: onDelta)
                } else {
                    let instruction = card.operation == .polish
                        ? "润色，保持原文语言、事实和意图，只输出润色后的文本，不添加说明"
                        : "解释这段文字的含义与关键术语"
                    let request = embedded && card.operation == .explain ? instruction + "，使用\(target.name)回答" : instruction
                    output = try await provider.aiAction(request, text: card.source, question: nil, config: config, onDelta: onDelta)
                }
            case .copy: return
            }
            guard !Task.isCancelled, activeModel === card, card.generation == generation else { return }
            card.translation = output; card.state = .done
            if card.operation == .translate || card.operation == .replace {
                TranslationHistoryStore.shared.record(
                    source: card.source,
                    translation: output,
                    targetLanguageName: target.name,
                    origin: "划词"
                )
            }
            QuickActionStatus.shared.finish(token, result: output) { [weak self, weak card] in
                guard let self, let card, self.activeModel === card, card.generation == generation else { return }
                self.showActiveResult()
            }
        } catch {
            guard !Task.isCancelled, activeModel === card, card.generation == generation else { return }
            card.error = error.localizedDescription; card.state = .failed
            QuickActionStatus.shared.fail(token, message: error.localizedDescription)
        }
    }

    private func startDictionaryLookup(card: SelectionCardModel,
                                       target: TargetLanguage,
                                       config: ProviderConfig,
                                       generation: UUID) {
        dictionaryTask?.cancel()
        card.dictionaryLoading = true
        let word = card.source.trimmingCharacters(in: .whitespacesAndNewlines)
        dictionaryTask = Task { [weak self, weak card] in
            do {
                let entry = try await DictionaryLookup.lookup(word, target: target, config: config)
                guard let self, let card, !Task.isCancelled,
                      self.activeModel === card, card.generation == generation else { return }
                card.dictionaryEntry = entry
                card.dictionaryLoading = false
            } catch {
                guard let self, let card,
                      self.activeModel === card, card.generation == generation else { return }
                card.dictionaryLoading = false
            }
        }
    }

    func toggleMultiEngineCompare(card: SelectionCardModel) {
        guard activeModel === card else { return }
        card.showMultiEngine.toggle()
        if card.showMultiEngine {
            if card.engineComparisons.isEmpty {
                runMultiEngineCompare(card: card)
            }
            card.isPinned = true
        }
    }

    func runMultiEngineCompare(card: SelectionCardModel) {
        guard activeModel === card, card.operation == .translate || card.operation == .replace else { return }
        compareTask?.cancel()
        let settings = AppSettings.shared
        let config = settings.providerConfig
        let target = TargetLanguage.find(card.targetLanguageCode) ?? settings.targetLanguage
        let source = settings.sourceLanguage
        let targets = TranslateRouter.compareTargets(selected: settings.compareProviderIDs, config: config)
        let generation = card.generation
        let primaryID: ProviderID = .openAI
        let primaryDoneText = (card.state == .done && !card.translation.isEmpty) ? card.translation : nil

        card.engineComparisons = targets.map { id in
            let state: TranslateRouter.EngineComparisonItem.State
            if id == primaryID, let text = primaryDoneText {
                state = .done(text)
            } else if !TranslateRouter.provider(id).isConfigured(config) {
                state = .unconfigured
            } else {
                state = .loading
            }
            return TranslateRouter.EngineComparisonItem(
                id: id,
                displayName: id.shortName,
                state: state
            )
        }

        let pendingIDs = card.engineComparisons.compactMap { item -> ProviderID? in
            if case .loading = item.state { return item.id }
            return nil
        }
        guard !pendingIDs.isEmpty else { return }

        let text = card.source
        compareTask = Task { [weak self, weak card] in
            await withTaskGroup(of: (ProviderID, TranslateRouter.EngineComparisonItem.State).self) { group in
                for id in pendingIDs {
                    group.addTask {
                        do {
                            let translated = try await TranslateRouter.translateSingle(
                                providerID: id,
                                text: text,
                                source: source,
                                target: target,
                                config: config
                            )
                            return (id, .done(translated))
                        } catch {
                            return (id, .failed(error.localizedDescription))
                        }
                    }
                }
                for await (id, state) in group {
                    guard let self, let card, !Task.isCancelled,
                          self.activeModel === card, card.generation == generation else { continue }
                    if let idx = card.engineComparisons.firstIndex(where: { $0.id == id }) {
                        card.engineComparisons[idx].state = state
                    }
                }
            }
        }
    }

    func adoptComparison(_ text: String, for card: SelectionCardModel) {
        guard activeModel === card, !card.writing, !card.didWrite else { return }
        card.translation = text
        card.state = .done
        card.isPinned = true
    }
    private func showActiveResult() {
        if embedded { OfficeReadingController.shared.reopenResult() } else { panel?.orderFrontRegardless() }
    }
    var hasStandaloneResult: Bool { !embedded && panel?.isVisible == true }
    var isVisible: Bool { embedded ? OfficeReadingController.shared.isVisible : panel?.isVisible == true }
    var isPinned: Bool { activeModel?.isPinned == true && panel?.isVisible == true }
    var hasManualResult: Bool { activeModel?.isHover == false && panel?.isVisible == true }
    func dismissHover() { if activeModel?.isHover == true && !isPinned { hide() } }
    func retry(card: SelectionCardModel) {
        guard activeModel === card, !card.writing, !card.didWrite else { return }
        translationTask?.cancel(); explainTask?.cancel(); conversationTask?.cancel()
        dictionaryTask?.cancel(); compareTask?.cancel()
        QuickActionStatus.shared.cancel(statusToken)
        card.generation = UUID(); card.translation = ""; card.error = nil; card.explanation = nil; card.explaining = false
        card.dictionaryEntry = nil; card.dictionaryLoading = false; card.engineComparisons = []
        card.conversation.removeAll(); card.pendingAttachments.removeAll(); card.conversationError = nil; card.state = .loading
        AppSettings.shared.targetLanguageCode = card.targetLanguageCode
        let token = QuickActionStatus.shared.begin(card.displayTitle); statusToken = token
        let generation = card.generation
        if let prompt = card.customActionPrompt {
            translationTask = Task { await executeCustom(card: card, prompt: prompt, token: token, generation: generation) }
        } else {
            translationTask = Task { await execute(card: card, token: token, generation: generation) }
            if card.showMultiEngine {
                runMultiEngineCompare(card: card)
            }
        }
    }
    func hide() {
        translationTask?.cancel(); explainTask?.cancel(); conversationTask?.cancel()
        dictionaryTask?.cancel(); compareTask?.cancel()
        QuickActionStatus.shared.cancel(statusToken)
        activeModel?.isPinned = false
        activeModel?.explaining = false
        activeModel?.dictionaryLoading = false
        activeModel?.conversationSending = false
        panel?.orderOut(nil)
        if embedded {
            embedded = false; activeModel?.generation = UUID(); activeModel = nil; writeSession = nil
            OfficeReadingController.shared.detachResult()
        }
    }
    func dismissIfUnpinned() { if !embedded && activeModel?.isPinned != true { hide() } }
    func contains(_ point: CGPoint) -> Bool { embedded ? OfficeReadingController.shared.contains(point) : (panel.map { $0.isVisible && $0.frame.contains(point) } ?? false) }

    func explain(card: SelectionCardModel) {
        explainTask?.cancel()
        conversationTask?.cancel()
        card.explanation = nil; card.explaining = true; card.conversation.removeAll(); card.conversationError = nil
        let config = AppSettings.shared.providerConfig
        explainTask = Task {
            do {
                let result = try await OpenAICompatibleProvider().explain(card.source, translation: card.translation, config: config) { [weak self, weak card] delta in
                    guard let self, let card, self.activeModel === card else { return }
                    card.explanation = (card.explanation ?? "") + delta
                }
                guard !Task.isCancelled, activeModel === card else { return }
                card.explanation = result
                self.expandForConversationIfNeeded()
            } catch {
                guard !Task.isCancelled, activeModel === card else { return }
                card.explanation = "解释失败：\(error.localizedDescription)"
            }
            card.explaining = false
        }
    }

    func sendConversationMessage(card: SelectionCardModel) {
        guard activeModel === card, card.conversationReady, !card.conversationSending else { return }
        let question = card.conversationDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = card.pendingAttachments
        guard !question.isEmpty || !attachments.isEmpty else { return }

        conversationTask?.cancel()
        let previous = card.conversation
        let userMessage = ExplanationMessage(role: .user,
            text: question.isEmpty ? "请结合图片继续解释。" : question,
            attachments: attachments)
        let assistantID = UUID()
        card.conversation.append(userMessage)
        card.conversation.append(ExplanationMessage(id: assistantID, role: .assistant, text: ""))
        card.conversationDraft = ""
        card.pendingAttachments.removeAll()
        card.conversationError = nil
        card.conversationSending = true
        card.isPinned = true
        expandForConversationIfNeeded()

        let config = AppSettings.shared.providerConfig
        let baseAnswer = card.conversationBaseAnswer
        conversationTask = Task {
            do {
                let answer = try await OpenAICompatibleProvider().continueExplanation(
                    source: card.source,
                    translation: [.translate, .replace, .polish].contains(card.operation) ? card.translation : nil,
                    initialAnswer: baseAnswer,
                    history: previous,
                    question: userMessage.text,
                    attachments: attachments,
                    config: config) { [weak self, weak card] delta in
                        guard let self, let card, self.activeModel === card,
                              let idx = card.conversation.firstIndex(where: { $0.id == assistantID }) else { return }
                        card.conversation[idx].text += delta
                    }
                guard !Task.isCancelled, activeModel === card else { return }
                if let idx = card.conversation.firstIndex(where: { $0.id == assistantID }) {
                    card.conversation[idx].text = answer
                } else {
                    card.conversation.append(ExplanationMessage(id: assistantID, role: .assistant, text: answer))
                }
            } catch {
                guard !Task.isCancelled, activeModel === card else { return }
                card.conversation.removeAll { $0.id == assistantID }
                if card.conversation.last?.id == userMessage.id { card.conversation.removeLast() }
                card.conversationDraft = question
                card.pendingAttachments = attachments
                card.conversationError = error.localizedDescription
            }
            card.conversationSending = false
        }
    }

    func chooseConversationImages(card: SelectionCardModel) {
        guard activeModel === card, !card.conversationSending else { return }
        guard AppSettings.shared.currentLLMCapabilityReport?.vision != .unsupported else {
            card.conversationError = "当前模型的视觉理解测试未通过。请在设置中更换模型，或重新测试能力。"
            return
        }
        card.isPinned = true
        NSApp.activate()
        let picker = NSOpenPanel()
        picker.title = "为解释添加图片"
        picker.prompt = "添加"
        picker.allowedContentTypes = [.image]
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.begin { [weak self, weak card] response in
            guard response == .OK, let self, let card, self.activeModel === card else { return }
            self.addConversationImages(picker.urls, to: card)
        }
    }

    func captureConversationScreenshot(card: SelectionCardModel) {
        guard activeModel === card, !card.conversationSending else { return }
        guard AppSettings.shared.currentLLMCapabilityReport?.vision != .unsupported else {
            card.conversationError = "当前模型的视觉理解测试未通过。请在设置中更换模型，或重新测试能力。"
            return
        }
        card.isPinned = true
        panel?.orderOut(nil)
        let wasEmbedded = embedded
        if wasEmbedded { OfficeReadingController.shared.beginAttachmentCapture() }
        ConversationScreenshotController.shared.start { [weak self, weak card] result in
            if wasEmbedded { OfficeReadingController.shared.endAttachmentCapture() }
            guard let self, let card, self.activeModel === card else { return }
            switch result {
            case .success(let attachment):
                self.append(attachment, to: card)
            case .failure(let error):
                if !(error is CancellationError) { card.conversationError = error.localizedDescription }
            }
            self.showActiveResult()
        }
    }

    func pasteConversationImages(card: SelectionCardModel, pasteboard: NSPasteboard = .general) {
        guard activeModel === card, !card.conversationSending else { return }
        guard AppSettings.shared.currentLLMCapabilityReport?.vision != .unsupported else {
            card.conversationError = "当前模型的视觉理解测试未通过。请在设置中更换模型，或重新测试能力。"
            return
        }
        do {
            let remaining = max(0, 4 - card.pendingAttachments.count)
            guard remaining > 0 else { card.conversationError = "一次最多添加 4 张图片。"; return }
            let images = try ExplanationAttachment.images(from: pasteboard, limit: remaining)
            guard !images.isEmpty else {
                card.conversationError = "剪贴板里没有可粘贴的图片。复制图片或截图后再试。"
                return
            }
            card.isPinned = true
            for image in images { append(image, to: card) }
        } catch {
            card.conversationError = "粘贴图片失败：\(error.localizedDescription)"
        }
    }

    func removeConversationAttachment(_ id: UUID, card: SelectionCardModel) {
        guard activeModel === card, !card.conversationSending else { return }
        card.pendingAttachments.removeAll { $0.id == id }
    }

    private func addConversationImages(_ urls: [URL], to card: SelectionCardModel) {
        for url in urls.prefix(max(0, 4 - card.pendingAttachments.count)) {
            do { append(try ExplanationAttachment.image(at: url), to: card) }
            catch { card.conversationError = "无法读取“\(url.lastPathComponent)”：\(error.localizedDescription)" }
        }
    }

    private func append(_ attachment: ExplanationAttachment, to card: SelectionCardModel) {
        guard card.pendingAttachments.count < 4 else {
            card.conversationError = "一次最多添加 4 张图片。"; return
        }
        card.pendingAttachments.append(attachment)
        card.conversationError = nil
        card.isPinned = true
        expandForConversationIfNeeded()
    }

    private func expandForConversationIfNeeded() {
        guard !embedded, let panel, let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let height = min(620, visible.height)
        guard panel.frame.height < height else { return }
        panel.setFrame(Self.clamped(NSRect(x: panel.frame.minX, y: panel.frame.maxY - height,
                                            width: max(500, panel.frame.width), height: height), to: visible), display: true)
    }

    func speak(_ text: String, languageCode: String? = nil) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: languageCode ?? AppSettings.shared.targetLanguageCode)
        speaker.stopSpeaking(at: .immediate)
        speaker.speak(utterance)
    }

    func replaceSelection(with text: String) { write(text, mode: .replaceSelection) }
    func insertTranslation(_ text: String) { write(text, mode: .insertAfterSelection) }
    private func write(_ text: String, mode: WriteBackSession.Mode) {
        guard let session = writeSession, let card = activeModel, card.canWrite, card.state == .done, !card.writing, !card.didWrite else { return }
        OfficeReadingController.shared.beginWrite()
        card.writing = true; card.error = nil
        panel?.orderOut(nil)
        Task {
            defer { card.writing = false; OfficeReadingController.shared.endWrite() }
            do {
                try await session.write(text, mode: mode)
                guard activeModel === card else { return }
                card.didWrite = true; card.isPinned = true
                card.writeMessage = mode == .replaceSelection ? "已替换选中内容 · 在原应用按 ⌘Z 可撤销" : "已插入到选区后 · 在原应用按 ⌘Z 可撤销"
                showActiveResult()
            }
            catch {
                guard activeModel === card else { return }
                if session.hasAttemptedWrite {
                    card.didWrite = true
                    card.error = "已发送写入，但核验未完成。请在原输入框检查，可按 ⌘Z 撤销。" + error.localizedDescription
                } else { card.error = error.localizedDescription }
                showActiveResult()
            }
        }
    }

    // MARK: - Selection capture

    static func selectedText() -> String? {
        guard let app = AppleScriptRunner.frontmostApp() else { return nil }
        return SelectionSnapshot.capture(from: app)?.text
    }

    // MARK: - Window

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = LingoFocusablePanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 220),
                            styleMask: [.borderless, .nonactivatingPanel, .resizable],
                            backing: .buffered, defer: false)
        panel.title = "LingoOS 划词翻译"
        panel.minSize = NSSize(width: 400, height: 260)
        panel.isMovableByWindowBackground = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let host = NSHostingController(rootView: AnyView(EmptyView()))
        host.sizingOptions = []
        panel.contentViewController = host
        self.panel = panel
        return panel
    }

    private func positionNearCursor(_ panel: NSPanel, isHover: Bool) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        let frame = Self.frame(near: mouse, visible: screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900),
                               isHover: isHover, prefersConversation: activeModel?.conversationReady == true)
        panel.setFrame(frame, display: true)
    }

    static func frame(near mouse: NSPoint, visible: NSRect, isHover: Bool = false, prefersConversation: Bool = false) -> NSRect {
        let desired = isHover ? NSSize(width: 400, height: 340) : prefersConversation ? NSSize(width: 500, height: 620) : NSSize(width: 460, height: 480)
        let size = NSSize(width: min(desired.width, visible.width), height: min(desired.height, visible.height))
        let x = min(max(mouse.x + 12, visible.minX), visible.maxX - size.width)
        let y = min(max(mouse.y - size.height - 8, visible.minY), visible.maxY - size.height)
        return NSRect(origin: NSPoint(x: x, y: y), size: size)
    }

    private static func clamped(_ rect: NSRect, to visible: NSRect) -> NSRect {
        let size = NSSize(width: min(rect.width, visible.width), height: min(rect.height, visible.height))
        return NSRect(x: min(max(rect.minX, visible.minX), visible.maxX - size.width),
                      y: min(max(rect.minY, visible.minY), visible.maxY - size.height),
                      width: size.width, height: size.height)
    }
}

struct ExplanationAttachment: Identifiable {
    let id: UUID
    let name: String
    let mimeType: String
    let data: Data

    init(id: UUID = UUID(), name: String, mimeType: String = "image/jpeg", data: Data) {
        self.id = id; self.name = name; self.mimeType = mimeType; self.data = data
    }

    var image: NSImage? { NSImage(data: data) }

    static func image(at url: URL, displayName: String? = nil) throws -> Self {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw CaptureError.providerUnavailable("图片格式无法读取。")
        }
        return try prepared(source: source, name: displayName ?? url.lastPathComponent)
    }

    static func image(_ image: NSImage, displayName: String = "粘贴的图片.jpg") throws -> Self {
        guard let data = image.tiffRepresentation,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw CaptureError.providerUnavailable("剪贴板图片无法读取。")
        }
        return try prepared(source: source, name: displayName)
    }

    static func images(from pasteboard: NSPasteboard, limit: Int) throws -> [Self] {
        guard limit > 0 else { return [] }
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [NSURL] ?? []).map { $0 as URL }
            .filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
        if !urls.isEmpty {
            return try urls.prefix(limit).map { try image(at: $0) }
        }
        let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage] ?? []
        return try images.prefix(limit).enumerated().map { index, image in
            try Self.image(image, displayName: images.count == 1 ? "粘贴的图片.jpg" : "粘贴的图片 \(index + 1).jpg")
        }
    }

    private static func prepared(source: CGImageSource, name: String) throws -> Self {
        guard
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
              ] as CFDictionary) else {
            throw CaptureError.providerUnavailable("图片格式无法读取。")
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.80]) else {
            throw CaptureError.providerUnavailable("图片压缩失败。")
        }
        return Self(name: name, data: data)
    }
}

struct ExplanationMessage: Identifiable {
    enum Role: Equatable { case user, assistant }
    let id: UUID
    let role: Role
    var text: String
    let attachments: [ExplanationAttachment]

    init(id: UUID = UUID(), role: Role, text: String, attachments: [ExplanationAttachment] = []) {
        self.id = id; self.role = role; self.text = text; self.attachments = attachments
    }
}

/// Observable payload for the floating card.
@MainActor
final class SelectionCardModel: ObservableObject {
    let source: String
    let operation: SelectionAction
    let canWrite: Bool
    @Published var isPinned = false
    @Published var targetLanguageCode = AppSettings.shared.targetLanguageCode
    @Published var writing = false
    @Published var editingTranslation = false
    @Published var didWrite = false
    @Published var writeMessage: String?
    var generation = UUID()
    var isHover = false
    var isPageSummary = false
    var targetDescription = "原选区"
    var readOnlyNote: String?
    var insertionTitle = "插入到选区后"
    @Published var translation: String = ""
    @Published var dictionaryEntry: DictionaryEntry?
    @Published var dictionaryLoading = false
    @Published var showMultiEngine = false
    @Published var engineComparisons: [TranslateRouter.EngineComparisonItem] = []
    var customActionTitle: String?
    var customActionIcon: String?
    var customActionPrompt: String?
    var displayTitle: String { customActionTitle ?? (isPageSummary ? "页面总结" : operation.resultLabel) }
    var displayIcon: String { customActionIcon ?? operation.icon }
    @Published var explanation: String?
    @Published var explaining = false
    @Published var conversation: [ExplanationMessage] = []
    @Published var pendingAttachments: [ExplanationAttachment] = []
    @Published var conversationDraft = ""
    @Published var conversationSending = false
    @Published var conversationError: String?
    @Published var error: String?
    @Published var state: State = .idle
    enum State { case idle, loading, done, failed }

    init(source: String, operation: SelectionAction = .translate, canWrite: Bool = false) {
        self.source = source; self.operation = operation; self.canWrite = canWrite
    }

    var conversationBaseAnswer: String {
        switch operation {
        case .explain, .summarize: return translation
        default: return explanation ?? ""
        }
    }
    var conversationReady: Bool {
        let answer = conversationBaseAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        return state == .done && !answer.isEmpty && !answer.hasPrefix("解释失败：") && !explaining
    }
}
