import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// A fixed header/footer surround a scrolling document; long text never compresses its siblings.
struct SelectionCardView: View {
    @ObservedObject var model: SelectionCardModel
    @State private var showFullSource = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                FloatingPanelDragArea(title: model.operation.resultLabel, icon: model.operation.icon, onDrag: { model.isPinned = true })
                Button { model.isPinned.toggle() } label: {
                    Image(systemName: model.isPinned ? "pin.fill" : "pin").foregroundStyle(model.isPinned ? .blue : .secondary)
                        .frame(width: 24, height: 28)
                }.buttonStyle(.plain).help(model.isPinned ? "取消固定：点击外部收起" : "固定结果浮层")
                Button { SelectionCardController.shared.speak(model.translation) } label: {
                    Image(systemName: "speaker.wave.2").frame(width: 24, height: 28)
                }.buttonStyle(.plain).help("朗读结果").disabled(model.state != .done)
                Button { SelectionCardController.shared.hide() } label: {
                    Image(systemName: "xmark").frame(width: 24, height: 28)
                }.buttonStyle(.plain).help("关闭结果")
            }.padding(.horizontal, 14).padding(.vertical, 7)
            Divider()
            HStack {
                Text(model.targetDescription).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).help(model.targetDescription)
                Spacer(minLength: 4)
                if model.operation == .translate || model.operation == .replace {
                    Picker("译为", selection: $model.targetLanguageCode) {
                        ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                    }.labelsHidden().frame(width: 126).disabled(model.writing || model.didWrite)
                        .onChange(of: model.targetLanguageCode) { _, _ in SelectionCardController.shared.retry(card: model) }
                }
            }.padding(.horizontal, 16).padding(.vertical, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("原文").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                            Spacer()
                            Button(showFullSource ? "收起原文" : "展开原文") { showFullSource.toggle() }
                                .font(.system(size: 10)).buttonStyle(.plain).foregroundStyle(.blue)
                        }
                        Text(model.source.isEmpty ? "尚未选中文字" : model.source)
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .lineLimit(showFullSource ? nil : 3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.operation.resultLabel).font(.system(size: 10, weight: .medium)).foregroundStyle(.blue)
                        switch model.state {
                        case .idle, .loading:
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("处理中…").font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        case .failed:
                            Text(model.error ?? "翻译失败，请重新选择文字。")
                                .font(.system(size: 12)).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        case .done:
                            if model.editingTranslation && !model.didWrite {
                                TextEditor(text: $model.translation).font(.system(size: 14)).frame(minHeight: 120)
                                    .padding(5).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.blue.opacity(0.3)))
                            } else {
                                Text(model.translation).font(.system(size: 15, weight: .medium))
                                    .lineSpacing(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                            if model.operation.canReplace && !model.didWrite {
                                Button(model.editingTranslation ? "完成编辑" : "编辑译文") { model.editingTranslation.toggle(); model.isPinned = true }
                                    .font(.caption).buttonStyle(.borderless)
                            }
                            if let message = model.writeMessage { Label(message, systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green) }
                            if model.isHover && !model.canWrite {
                                Text("当前为阅读预览；选中文字后，可翻译并确认替换或插入。")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else if let note = model.readOnlyNote {
                                Text(note).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let error = model.error, model.state == .done {
                        Text(error).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    if model.operation == .replace { Text("核对译文后，点击下方「替换选中内容」写回原选区。")
                        .font(.caption).foregroundStyle(.secondary) }
                    if model.explaining || model.explanation != nil {
                        Divider()
                        Text("AI 解释").font(.system(size: 10, weight: .medium)).foregroundStyle(.blue)
                        if model.explaining {
                            HStack { ProgressView().controlSize(.small); Text("AI 理解中…").font(.system(size: 12)) }
                        } else if let explanation = model.explanation {
                            Text(explanation).font(.system(size: 12)).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }
                    if model.conversationReady || !model.conversation.isEmpty {
                        ExplanationConversationHistory(model: model)
                    }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            if model.conversationReady {
                ExplanationConversationComposer(model: model)
            }
            if model.operation != .explain {
                if model.conversationReady { Divider() }
                VStack(spacing: 8) {
                HStack(spacing: 8) {
                    if model.state == .failed {
                        chip("重试", icon: "arrow.clockwise") { SelectionCardController.shared.retry(card: model) }
                    } else {
                        chip(model.operation == .summarize ? "复制总结" : "复制译文", icon: "doc.on.doc") {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(model.translation, forType: .string)
                        }.disabled(model.state != .done)
                        if model.operation == .translate || model.operation == .replace {
                            chip(model.explanation == nil ? "解释" : "重新解释", icon: "sparkles") { SelectionCardController.shared.explain(card: model) }
                                .disabled(model.state != .done || model.explaining)
                        }
                    }
                    Spacer(minLength: 0)
                    if model.writing { ProgressView().controlSize(.small) }
                }
                if model.canWrite && model.operation.canReplace && !model.didWrite {
                    HStack(spacing: 8) {
                        chip("替换选中内容", icon: "square.and.pencil", primary: true) { SelectionCardController.shared.replaceSelection(with: model.translation) }
                        chip(model.insertionTitle, icon: "plus.square") { SelectionCardController.shared.insertTranslation(model.translation) }
                        Spacer(minLength: 0)
                    }.disabled(model.state != .done || model.translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                }.disabled(model.writing).padding(12)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.10)))
    }

    private func chip(_ title: String, icon: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 7)
                .background(Capsule().fill(primary ? LingoTheme.accent : Color.blue.opacity(0.10)))
                .foregroundStyle(primary ? Color.white : Color.blue)
        }.buttonStyle(.plain)
    }
}

struct ExplanationConversationHistory: View {
    @ObservedObject var model: SelectionCardModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("继续对话").font(.system(size: 10, weight: .medium)).foregroundStyle(.blue)
            if model.conversation.isEmpty {
                Text(model.operation == .summarize
                     ? "可以针对这次总结继续提问，也可以添加截图或图片补充上下文。"
                     : "可以针对这次结果继续提问，也可以添加截图或图片补充上下文。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(model.conversation) { message in
                HStack {
                    if message.role == .user { Spacer(minLength: 44) }
                    VStack(alignment: .leading, spacing: 7) {
                        if !message.attachments.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(message.attachments) { attachment in
                                        if let image = attachment.image {
                                            Image(nsImage: image).resizable().scaledToFill()
                                                .frame(width: 64, height: 48).clipShape(RoundedRectangle(cornerRadius: 6))
                                                .help(attachment.name)
                                        }
                                    }
                                }
                            }
                        }
                        Text(message.text).font(.system(size: 12)).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 9)
                    .background(message.role == .user ? Color.blue.opacity(0.10) : Color.primary.opacity(0.055),
                                in: RoundedRectangle(cornerRadius: 10))
                    if message.role == .assistant { Spacer(minLength: 44) }
                }
            }
            if model.conversationSending {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("正在结合上下文回答…").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ExplanationConversationComposer: View {
    @ObservedObject var model: SelectionCardModel
    @ObservedObject private var settings = AppSettings.shared
    @FocusState private var questionFocused: Bool

    private var canSend: Bool {
        !model.conversationSending && (!model.conversationDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.pendingAttachments.isEmpty)
    }

    private var visionUnsupported: Bool {
        settings.currentLLMCapabilityReport?.vision == .unsupported
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.pendingAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.pendingAttachments) { attachment in
                            ZStack(alignment: .topTrailing) {
                                if let image = attachment.image {
                                    Image(nsImage: image).resizable().scaledToFill()
                                        .frame(width: 66, height: 50).clipShape(RoundedRectangle(cornerRadius: 7))
                                }
                                Button {
                                    SelectionCardController.shared.removeConversationAttachment(attachment.id, card: model)
                                } label: {
                                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.65))
                                }.buttonStyle(.plain).offset(x: 5, y: -5)
                            }.help(attachment.name)
                        }
                    }.padding(.top, 5).padding(.trailing, 5)
                }
            }
            VStack(spacing: 0) {
                TextField(model.operation == .summarize ? "继续追问这次总结…" : "继续追问这次结果…",
                          text: $model.conversationDraft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 12)).lineLimit(1...4)
                    .focused($questionFocused)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .disabled(model.conversationSending)
                    .onSubmit { if canSend { SelectionCardController.shared.sendConversationMessage(card: model) } }
                    .onPasteCommand(of: [.image]) { _ in
                        SelectionCardController.shared.pasteConversationImages(card: model)
                    }
                Divider().padding(.horizontal, 10)
                HStack(spacing: 5) {
                    composerAction("图片", icon: "photo") {
                        SelectionCardController.shared.chooseConversationImages(card: model)
                    }.disabled(visionUnsupported).help(visionUnsupported ? "当前模型的视觉理解测试未通过" : "从本机选择图片，最多 4 张")
                    composerAction("截图", icon: "viewfinder") {
                        SelectionCardController.shared.captureConversationScreenshot(card: model)
                    }.disabled(visionUnsupported).help(visionUnsupported ? "当前模型的视觉理解测试未通过" : "框选屏幕区域并加入本次提问")
                    composerAction("粘贴", icon: "clipboard") {
                        SelectionCardController.shared.pasteConversationImages(card: model)
                    }.disabled(visionUnsupported).help(visionUnsupported ? "当前模型的视觉理解测试未通过" : "粘贴剪贴板里的图片（也可在输入框按 ⌘V）")
                    if model.operation == .explain {
                        composerAction("复制", icon: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(model.translation, forType: .string)
                        }.help("复制解释")
                    }
                    Spacer(minLength: 6)
                    if model.conversationSending {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("回答中").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    Button { SelectionCardController.shared.sendConversationMessage(card: model) } label: {
                        Label("发送", systemImage: "arrow.up")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 11).frame(height: 28)
                            .foregroundStyle(canSend ? Color.white : Color.secondary)
                            .background(canSend ? Color.blue : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).disabled(!canSend).help("发送问题")
                }.padding(7).disabled(model.conversationSending)
            }
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
            if let error = model.conversationError {
                Text(error).font(.system(size: 10)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else if visionUnsupported {
                Text("当前模型未通过视觉理解测试，图片和截图暂不可用。")
                    .font(.system(size: 10)).foregroundStyle(.orange)
            }
        }.padding(.horizontal, 12).padding(.vertical, 10)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func composerAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 10, weight: .medium))
                .padding(.horizontal, 7).frame(height: 27)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain)
    }
}
