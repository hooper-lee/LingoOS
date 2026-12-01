import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// A fixed header/footer surround a scrolling document; long text never compresses its siblings.
struct SelectionCardView: View {
    @ObservedObject var model: SelectionCardModel
    @State private var showFullSource = false
    @State private var showPageSource = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                FloatingPanelDragArea(
                    title: model.displayTitle,
                    icon: model.displayIcon,
                    onDrag: { model.isPinned = true }
                )
                Button { model.isPinned.toggle() } label: {
                    Image(systemName: model.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(MacIconButtonStyle(active: model.isPinned))
                .help(model.isPinned ? "取消固定：点击外部收起" : "固定结果浮层")

                Button { SelectionCardController.shared.speak(model.translation) } label: {
                    Image(systemName: "speaker.wave.2")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(MacIconButtonStyle())
                .help("朗读结果")
                .disabled(model.state != .done)

                Button { SelectionCardController.shared.hide() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(MacIconButtonStyle())
                .help("关闭结果")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()

            HStack {
                Text(model.targetDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(model.targetDescription)
                Spacer(minLength: 6)
                if model.isPageSummary {
                    Button(showPageSource ? "收起原文" : "查看原文") {
                        showPageSource.toggle()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                } else if model.operation == .translate || model.operation == .replace {
                    Picker("译为", selection: $model.targetLanguageCode) {
                        ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                    }
                    .labelsHidden()
                    .frame(width: 126)
                    .disabled(model.writing || model.didWrite)
                    .onChange(of: model.targetLanguageCode) { _, _ in
                        SelectionCardController.shared.retry(card: model)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !model.isPageSummary || showPageSource {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("原文")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if !model.isPageSummary {
                                    Button(showFullSource ? "收起原文" : "展开原文") {
                                        showFullSource.toggle()
                                    }
                                    .font(.caption)
                                    .buttonStyle(.link)
                                }
                            }
                            Text(model.source.isEmpty ? "尚未选中文字" : model.source)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(model.isPageSummary ? 8 : (showFullSource ? nil : 3))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Divider()
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        if !model.isPageSummary {
                            Text(model.displayTitle)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                        }

                        switch model.state {
                        case .idle, .loading:
                            if !model.translation.isEmpty {
                                Text(model.translation)
                                    .font(.system(size: 14, weight: .medium))
                                    .lineSpacing(4)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(model.translation.isEmpty ? "处理中…" : "生成中…")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        case .failed:
                            Text(model.error ?? "翻译失败，请重新选择文字。")
                                .font(.callout)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        case .done:
                            if model.editingTranslation && !model.didWrite {
                                TextEditor(text: $model.translation)
                                    .font(.body)
                                    .scrollContentBackground(.hidden)
                                    .frame(minHeight: 120)
                                    .padding(6)
                                    .background(LingoTheme.textSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1)
                                    )
                            } else {
                                Text(model.translation)
                                    .font(.system(size: 14, weight: .medium))
                                    .lineSpacing(4)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                            if model.operation.canReplace && !model.didWrite {
                                Button(model.editingTranslation ? "完成编辑" : "编辑译文") {
                                    model.editingTranslation.toggle()
                                    model.isPinned = true
                                }
                                .font(.caption)
                                .buttonStyle(.borderless)
                            }
                            if let message = model.writeMessage {
                                Label(message, systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                            if model.isHover && !model.canWrite {
                                Text("当前为阅读预览；选中文字后，可翻译并确认替换或插入。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if let note = model.readOnlyNote {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let error = model.error, model.state == .done {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if model.operation == .replace {
                        Text("核对译文后，点击下方「替换选中内容」写回原选区。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if model.operation == .translate && (model.dictionaryLoading || model.dictionaryEntry != nil) {
                        DictionaryResultSection(
                            entry: model.dictionaryEntry,
                            loading: model.dictionaryLoading,
                            onSpeak: { text, lang in SelectionCardController.shared.speak(text, languageCode: lang) }
                        )
                    }
                    if (model.operation == .translate || model.operation == .replace) && model.showMultiEngine {
                        MultiEngineCompareSection(
                            items: model.engineComparisons,
                            canAdopt: !model.writing && !model.didWrite,
                            onAdopt: { SelectionCardController.shared.adoptComparison($0, for: model) }
                        )
                    }
                    if model.explaining || model.explanation != nil {
                        Divider()
                        Text("AI 解释")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                        if let explanation = model.explanation, !explanation.isEmpty {
                            Text(explanation)
                                .font(.callout)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        if model.explaining {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("AI 理解中…").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if model.conversationReady || !model.conversation.isEmpty {
                        ExplanationConversationHistory(model: model)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            if model.conversationReady {
                ExplanationConversationComposer(model: model)
            }

            if model.operation != .explain && !(model.operation == .summarize && model.conversationReady) {
                if model.conversationReady { Divider() }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if model.state == .failed {
                            Button {
                                SelectionCardController.shared.retry(card: model)
                            } label: {
                                Label("重试", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered)
                        } else {
                            CopyActionButton(
                                title: model.operation == .summarize ? "复制总结" : "复制译文",
                                style: .bordered,
                                font: .callout
                            ) { model.translation }
                                .disabled(model.state != .done)

                            if model.operation == .translate || model.operation == .replace {
                                Button {
                                    SelectionCardController.shared.explain(card: model)
                                } label: {
                                    Label(model.explanation == nil ? "解释" : "重新解释", systemImage: "sparkles")
                                }
                                .buttonStyle(.bordered)
                                .disabled(model.state != .done || model.explaining)

                                Button {
                                    SelectionCardController.shared.toggleMultiEngineCompare(card: model)
                                } label: {
                                    Label("多引擎对比", systemImage: "rectangle.split.3x1")
                                }
                                .buttonStyle(.bordered)
                                .tint(model.showMultiEngine ? Color.accentColor : nil)
                            }
                        }
                        Spacer(minLength: 0)
                        if model.writing { ProgressView().controlSize(.small) }
                    }

                    if model.canWrite && model.operation.canReplace && !model.didWrite {
                        HStack(spacing: 8) {
                            Button {
                                SelectionCardController.shared.replaceSelection(with: model.translation)
                            } label: {
                                Label("替换选中内容", systemImage: "square.and.pencil")
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                SelectionCardController.shared.insertTranslation(model.translation)
                            } label: {
                                Label(model.insertionTitle, systemImage: "plus.square")
                            }
                            .buttonStyle(.bordered)

                            Spacer(minLength: 0)
                        }
                        .disabled(model.state != .done || model.translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .disabled(model.writing)
                .padding(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .floatingPanelShell(cornerRadius: 14)
    }
}

struct ExplanationConversationHistory: View {
    @ObservedObject var model: SelectionCardModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("继续对话")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
            if model.conversation.isEmpty {
                Text(model.operation == .summarize
                     ? "可以针对这次总结继续提问，也可以添加截图或图片补充上下文。"
                     : "可以针对这次结果继续提问，也可以添加截图或图片补充上下文。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                                                .frame(width: 64, height: 48)
                                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                                .help(attachment.name)
                                        }
                                    }
                                }
                            }
                        }
                        Text(message.text)
                            .font(.callout)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(
                        message.role == .user ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    if message.role == .assistant { Spacer(minLength: 44) }
                }
            }
            if model.conversationSending {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("正在结合上下文回答…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                                        .frame(width: 66, height: 50)
                                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                                Button {
                                    SelectionCardController.shared.removeConversationAttachment(attachment.id, card: model)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.65))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 5, y: -5)
                            }
                            .help(attachment.name)
                        }
                    }
                    .padding(.top, 5)
                    .padding(.trailing, 5)
                }
            }

            VStack(spacing: 0) {
                TextField(
                    model.operation == .summarize ? "继续追问这次总结…" : "继续追问这次结果…",
                    text: $model.conversationDraft,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.callout)
                .lineLimit(1...4)
                .focused($questionFocused)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .disabled(model.conversationSending)
                .onSubmit { if canSend { SelectionCardController.shared.sendConversationMessage(card: model) } }
                .onPasteCommand(of: [.image]) { _ in
                    SelectionCardController.shared.pasteConversationImages(card: model)
                }

                Divider().padding(.horizontal, 8)

                HStack(spacing: 4) {
                    composerAction("图片", icon: "photo") {
                        SelectionCardController.shared.chooseConversationImages(card: model)
                    }
                    .disabled(visionUnsupported)
                    .help(visionUnsupported ? "当前模型的视觉理解测试未通过" : "从本机选择图片，最多 4 张")

                    composerAction("截图", icon: "viewfinder") {
                        SelectionCardController.shared.captureConversationScreenshot(card: model)
                    }
                    .disabled(visionUnsupported)
                    .help(visionUnsupported ? "当前模型的视觉理解测试未通过" : "框选屏幕区域并加入本次提问")

                    composerAction("粘贴", icon: "clipboard") {
                        SelectionCardController.shared.pasteConversationImages(card: model)
                    }
                    .disabled(visionUnsupported)
                    .help(visionUnsupported ? "当前模型的视觉理解测试未通过" : "粘贴剪贴板里的图片（也可在输入框按 ⌘V）")

                    if model.operation == .explain || model.operation == .summarize {
                        CopyActionButton(
                            title: model.operation == .summarize ? "复制总结" : "复制",
                            style: .hoverChip,
                            font: .caption
                        ) {
                            model.translation
                        }
                        .help(model.operation == .summarize ? "复制总结" : "复制解释")
                    }

                    Spacer(minLength: 6)

                    if model.conversationSending {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("回答中").font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        SelectionCardController.shared.sendConversationMessage(card: model)
                    } label: {
                        Label("发送", systemImage: "arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canSend)
                    .help("发送问题")
                }
                .padding(7)
                .disabled(model.conversationSending)
            }
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(LingoTheme.hairline.opacity(0.6), lineWidth: 1)
            )

            if let error = model.conversationError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if visionUnsupported {
                Text("当前模型未通过视觉理解测试，图片和截图暂不可用。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func composerAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 7)
                .frame(height: 26)
        }
        .buttonStyle(MacHoverButtonStyle(cornerRadius: 6))
    }
}

struct DictionaryResultSection: View {
    let entry: DictionaryEntry?
    let loading: Bool
    var onSpeak: (String, String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "character.book.closed.fill")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text("词典释义")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                Spacer()
                if let sourceLabel = entry?.sourceLabel {
                    Text(sourceLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
            }

            if let entry {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(entry.word)
                            .font(.headline)
                            .textSelection(.enabled)
                        if let us = entry.phoneticUS {
                            Button { onSpeak(entry.word, "en-US") } label: {
                                Label("美 \(us)", systemImage: "speaker.wave.2")
                                    .font(.caption)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                            }
                            .buttonStyle(MacHoverButtonStyle(cornerRadius: 6))
                        }
                        if let uk = entry.phoneticUK {
                            Button { onSpeak(entry.word, "en-GB") } label: {
                                Label("英 \(uk)", systemImage: "speaker.wave.2")
                                    .font(.caption)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                            }
                            .buttonStyle(MacHoverButtonStyle(cornerRadius: 6))
                        }
                    }

                    ForEach(entry.definitions) { def in
                        HStack(alignment: .top, spacing: 6) {
                            Text(def.partOfSpeech)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            Text(def.meanings.joined(separator: "；"))
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }

                    if !entry.phrases.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("常见搭配")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            ForEach(entry.phrases) { item in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(item.phrase)
                                        .font(.caption.weight(.semibold))
                                        .textSelection(.enabled)
                                    Text(item.meaning)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }

                    if !entry.examples.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("双语例句")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            ForEach(entry.examples) { example in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(example.source)
                                        .font(.caption)
                                        .textSelection(.enabled)
                                    Text(example.translation)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }

                    if !entry.synonyms.isEmpty {
                        HStack(spacing: 5) {
                            Text("同近义")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(entry.synonyms, id: \.self) { synonym in
                                        Text(synonym)
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if loading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("正在查询音标与词典释义…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MultiEngineCompareSection: View {
    let items: [TranslateRouter.EngineComparisonItem]
    let canAdopt: Bool
    var onAdopt: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "rectangle.split.3x1")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text("多引擎并行对比")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(item.displayName)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.10), in: Capsule())
                        Spacer()
                        if case .done(let text) = item.state {
                            if canAdopt {
                                Button("采用") { onAdopt(text) }
                                    .font(.caption2)
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(Color.accentColor)
                            }
                            CopyActionButton(title: "复制", style: .hoverChip, font: .caption2) { text }
                        }
                    }
                    switch item.state {
                    case .loading:
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("翻译中…").font(.caption).foregroundStyle(.secondary)
                        }
                    case .done(let text):
                        Text(text)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    case .failed(let message):
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    case .unconfigured:
                        Text("未配置")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
