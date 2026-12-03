import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Persistent conversation state for the AI workspace. MainView owns this model so a
/// conversation survives navigation to another workspace pane.
@MainActor
final class AIAssistantModel: ObservableObject {
    static let shared = AIAssistantModel()
    enum Action: String, CaseIterable, Identifiable {
        case explain = "解释"
        case summarize = "总结"
        case polish = "润色"
        case rewrite = "改写"
        case expand = "扩写"
        case reply = "回复"
        case terminology = "术语"

        var id: String { rawValue }
        var prompt: String {
            switch self {
            case .explain: return "请解释这段内容的含义、语气和关键背景。"
            case .summarize: return "请总结这段内容，提炼主要结论和行动项。"
            case .polish: return "请润色这段内容，保持事实和原意，并说明关键修改。"
            case .rewrite: return "请改写这段内容，使表达更清楚自然。"
            case .expand: return "请扩写这段内容，补充必要细节但不要虚构事实。"
            case .reply: return "请根据这段内容拟一份合适的回复。"
            case .terminology: return "请提取并解释这段内容里的关键术语，必要时给出统一译法。"
            }
        }
    }

    @Published var subject = ""
    @Published var draft = ""
    @Published var messages: [ExplanationMessage] = []
    @Published var pendingAttachments: [ExplanationAttachment] = []
    @Published var sending = false
    @Published var error: String?
    @Published var contextExpanded = true

    private var requestTask: Task<Void, Never>?

    var canSend: Bool {
        !sending && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty)
    }

    func loadSubject(_ text: String) {
        subject = text
        error = nil
        contextExpanded = true
    }

    func loadConversationContext(subject: String, assistantSummary: String) {
        requestTask?.cancel()
        sending = false
        self.subject = subject
        draft = ""
        error = nil
        pendingAttachments.removeAll()
        contextExpanded = false
        let trimmed = assistantSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        messages = trimmed.isEmpty ? [] : [ExplanationMessage(role: .assistant, text: trimmed)]
    }

    func send(action: Action? = nil, settings: AppSettings) {
        guard !sending else { return }
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = action?.prompt ?? (typed.isEmpty && !pendingAttachments.isEmpty ? "请分析这些图片，并结合已有上下文回答。" : typed)
        guard !prompt.isEmpty else { return }
        if action != nil && subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingAttachments.isEmpty {
            error = "先输入上下文内容，或添加一张图片。"
            return
        }

        requestTask?.cancel()
        let history = messages
        let attachments = pendingAttachments
        let userMessage = ExplanationMessage(role: .user, text: prompt, attachments: attachments)
        let assistantID = UUID()
        messages.append(userMessage)
        messages.append(ExplanationMessage(id: assistantID, role: .assistant, text: ""))
        contextExpanded = false
        draft = ""
        pendingAttachments.removeAll()
        error = nil
        sending = true
        let context = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = settings.providerConfig

        requestTask = Task { [weak self] in
            guard let self else { return }
            do {
                let answer = try await OpenAICompatibleProvider().continueAIAssistant(
                    subject: context,
                    history: history,
                    prompt: prompt,
                    attachments: attachments,
                    config: config) { [weak self] delta in
                        guard let self, let idx = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                        self.messages[idx].text += delta
                    }
                guard !Task.isCancelled else { return }
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].text = answer
                } else {
                    self.messages.append(ExplanationMessage(id: assistantID, role: .assistant, text: answer))
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.messages.removeAll { $0.id == assistantID }
                if self.messages.last?.id == userMessage.id { self.messages.removeLast() }
                if action == nil { self.draft = typed }
                self.pendingAttachments = attachments
                self.error = error.localizedDescription
            }
            self.sending = false
        }
    }

    func clearConversation() {
        requestTask?.cancel()
        sending = false
        messages.removeAll()
        pendingAttachments.removeAll()
        draft = ""
        error = nil
        contextExpanded = true
    }

    func chooseImages() {
        guard imageInputAllowed, !sending else { return }
        NSApp.activate(ignoringOtherApps: true)
        let picker = NSOpenPanel()
        picker.title = "为对话添加图片"
        picker.prompt = "添加"
        picker.allowedContentTypes = [.image]
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.begin { [weak self] response in
            guard response == .OK, let self else { return }
            for url in picker.urls.prefix(max(0, 4 - self.pendingAttachments.count)) {
                do { try self.append(ExplanationAttachment.image(at: url)) }
                catch { self.error = "无法读取“\(url.lastPathComponent)”：\(error.localizedDescription)" }
            }
        }
    }

    func pasteImages(_ pasteboard: NSPasteboard = .general) {
        guard imageInputAllowed, !sending else { return }
        do {
            let remaining = max(0, 4 - pendingAttachments.count)
            guard remaining > 0 else { error = "一次最多添加 4 张图片。"; return }
            let images = try ExplanationAttachment.images(from: pasteboard, limit: remaining)
            guard !images.isEmpty else {
                error = "剪贴板里没有可粘贴的图片。复制图片或截图后再试。"
                return
            }
            for image in images { try append(image) }
        } catch let pasteError {
            error = "粘贴图片失败：\(pasteError.localizedDescription)"
        }
    }

    func captureScreenshot() {
        guard imageInputAllowed, !sending else { return }
        MainWindowController.shared.orderOutForCapture()
        ConversationScreenshotController.shared.start { [weak self] result in
            MainWindowController.shared.orderInAfterCapture()
            guard let self else { return }
            switch result {
            case .success(let attachment):
                do { try self.append(attachment) } catch { self.error = error.localizedDescription }
            case .failure(let error):
                if !(error is CancellationError) { self.error = error.localizedDescription }
            }
        }
    }

    func removeAttachment(_ id: UUID) {
        guard !sending else { return }
        pendingAttachments.removeAll { $0.id == id }
    }

    private var imageInputAllowed: Bool {
        if AppSettings.shared.currentLLMCapabilityReport?.vision == .unsupported {
            error = "当前模型的视觉理解测试未通过。请在设置中更换模型，或重新测试能力。"
            return false
        }
        return true
    }

    private func append(_ attachment: ExplanationAttachment) throws {
        guard pendingAttachments.count < 4 else {
            throw CaptureError.providerUnavailable("一次最多添加 4 张图片。")
        }
        pendingAttachments.append(attachment)
        error = nil
    }
}

struct AIPane: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var model: AIAssistantModel
    @FocusState private var composerFocused: Bool

    private var visionUnsupported: Bool {
        settings.currentLLMCapabilityReport?.vision == .unsupported
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("把文字和图片放进同一段连续对话，解释、总结、润色与回复。")
                .font(.callout)
                .foregroundStyle(.secondary)

            contextCard
            actionBar
            conversationCard
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    private var contextCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("上下文内容（可选）")
                    .font(.headline)
                    .lineLimit(1)
                if !model.contextExpanded {
                    Text(contextPreview)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(-1)
                }
                Spacer(minLength: 8)
                if model.contextExpanded {
                    Button("载入上次抓取") { model.loadSubject(state.page?.fullText ?? "") }
                        .disabled(state.page == nil || model.sending)
                    Button("粘贴文本") { model.loadSubject(NSPasteboard.general.string(forType: .string) ?? "") }
                        .disabled(model.sending)
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { model.contextExpanded.toggle() }
                } label: {
                    Label(model.contextExpanded ? "收起" : "编辑上下文",
                          systemImage: model.contextExpanded ? "chevron.up" : "square.and.pencil")
                }.disabled(model.sending)
            }
            if model.contextExpanded {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $model.subject)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .disabled(model.sending)
                    if model.subject.isEmpty {
                        Text("输入或粘贴需要理解的内容；也可以直接在下方对话中添加图片。")
                            .font(.body).foregroundStyle(.tertiary)
                            .padding(13).allowsHitTesting(false)
                    }
                }
                .frame(height: 68)
                .background(LingoTheme.textSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(LingoTheme.hairline.opacity(0.65)))
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(model.contextExpanded ? 0 : 12)
        .background(model.contextExpanded ? Color.clear : LingoTheme.cardSurface,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if !model.contextExpanded {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LingoTheme.hairline.opacity(0.55))
            }
        }
    }

    private var contextPreview: String {
        let text = model.subject.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        return text.isEmpty ? "未设置，可直接用图片或问题对话" : text
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AIAssistantModel.Action.allCases) { action in
                        Button { model.send(action: action, settings: settings) } label: {
                            Text(action.rawValue)
                                .font(.callout.weight(.medium))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                        }
                        .buttonStyle(MacHoverButtonStyle(selected: true, cornerRadius: 16))
                        .disabled(model.sending || (model.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.pendingAttachments.isEmpty))
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            Text(model.subject.isEmpty ? "可直接上传图片提问" : "上下文：\(model.subject.count) 字")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(minWidth: 0, maxWidth: .infinity)
    }

    private var conversationCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("连续对话").font(.headline)
                if !model.messages.isEmpty {
                    Text("\(model.messages.count) 条消息").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("清空对话") { model.clearConversation() }
                    .disabled(model.messages.isEmpty || model.sending)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if model.messages.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.system(size: 24)).foregroundStyle(LingoTheme.accent.opacity(0.7))
                                Text("选择上方操作，或在下方直接提问。")
                                    .font(.system(size: 13, weight: .medium))
                                Text("支持连续追问、选择图片、粘贴图片和框选截图。")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity).padding(.vertical, 20)
                        }
                        ForEach(model.messages) { message in
                            assistantMessage(message).id(message.id)
                        }
                        if model.sending {
                            HStack(spacing: 7) {
                                ProgressView().controlSize(.small)
                                Text("正在结合上下文回答…").font(.system(size: 11)).foregroundStyle(.secondary)
                            }.id("sending")
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                }
                .onChange(of: model.messages.count) { _, _ in
                    withAnimation { proxy.scrollTo(model.messages.last?.id, anchor: .bottom) }
                }
                .onChange(of: model.sending) { _, sending in
                    if sending { withAnimation { proxy.scrollTo("sending", anchor: .bottom) } }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 80, maxHeight: .infinity)

            Divider()
            composer
                .frame(minWidth: 0, maxWidth: .infinity)
                .layoutPriority(1)
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .layoutPriority(1)
        .background(LingoTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LingoTheme.hairline.opacity(0.55)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func assistantMessage(_ message: ExplanationMessage) -> some View {
        HStack(alignment: .bottom) {
            if message.role == .user { Spacer(minLength: 36) }
            VStack(alignment: .leading, spacing: 8) {
                if !message.attachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(message.attachments) { attachment in
                                if let image = attachment.image {
                                    Image(nsImage: image).resizable().scaledToFill()
                                        .frame(width: 92, height: 68).clipShape(RoundedRectangle(cornerRadius: 8))
                                        .help(attachment.name)
                                }
                            }
                        }
                    }
                }
                if message.text.isEmpty && message.role == .assistant && model.sending {
                    ProgressView().controlSize(.small)
                } else {
                    Text(message.text)
                        .font(.body).lineSpacing(4)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if message.role == .assistant && !message.text.isEmpty {
                        CopyActionButton(title: "复制", style: .hoverChip, font: .caption) {
                            message.text
                        }
                    }
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 13).padding(.vertical, 10)
            .background(message.role == .user ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.055),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if message.role == .assistant { Spacer(minLength: 36) }
        }.frame(minWidth: 0, maxWidth: .infinity)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.pendingAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.pendingAttachments) { attachment in
                            ZStack(alignment: .topTrailing) {
                                if let image = attachment.image {
                                    Image(nsImage: image).resizable().scaledToFill()
                                        .frame(width: 72, height: 54).clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                Button { model.removeAttachment(attachment.id) } label: {
                                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.65))
                                }.buttonStyle(.plain).offset(x: 5, y: -5)
                            }.help(attachment.name)
                        }
                    }.padding(.top, 5).padding(.trailing, 5)
                }
            }

            TextField("继续提问，或添加图片后提问…", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain).font(.body).lineLimit(1...4)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .focused($composerFocused)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .disabled(model.sending)
                .onSubmit { if model.canSend { model.send(settings: settings) } }
                .onPasteCommand(of: [.image]) { _ in model.pasteImages() }

            Divider()
            HStack(spacing: 6) {
                composerButton("上传图片", icon: "photo") { model.chooseImages() }
                    .disabled(visionUnsupported).help(visionUnsupported ? "当前模型未通过视觉能力测试" : "从本机选择图片，最多 4 张")
                composerButton("截图", icon: "viewfinder") { model.captureScreenshot() }
                    .disabled(visionUnsupported).help(visionUnsupported ? "当前模型未通过视觉能力测试" : "框选屏幕区域并加入本次提问")
                composerButton("粘贴图片", icon: "clipboard") { model.pasteImages() }
                    .disabled(visionUnsupported).help(visionUnsupported ? "当前模型未通过视觉能力测试" : "粘贴剪贴板图片，也可在输入框按 ⌘V")
                Spacer(minLength: 4)
                if model.sending { ProgressView().controlSize(.small) }
                Button { model.send(settings: settings) } label: {
                    Label("发送", systemImage: "arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canSend)
            }

            if let error = model.error {
                Text(error).font(.caption).foregroundStyle(.orange)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            } else if visionUnsupported {
                Text("当前模型未通过视觉理解测试，图片、粘贴图片和截图暂不可用。")
                    .font(.caption).foregroundStyle(.orange)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(12)
    }

    private func composerButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .frame(height: 28)
        }
        .buttonStyle(MacHoverButtonStyle(cornerRadius: 7))
        .disabled(model.sending)
    }
}
