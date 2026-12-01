import SwiftUI
import AppKit

/// The full read/write workflow stays in one visible workspace, including errors and results.
@MainActor
final class TextWorkspaceModel: ObservableObject {
    static let shared = TextWorkspaceModel()
    enum Mode: String, CaseIterable { case read = "阅读翻译", write = "写作翻译" }
    @Published var mode: Mode = .read
    @Published var source = ""
    @Published var output = ""
    @Published var tone: InputComposerController.Tone = .natural
    @Published var autoTranslate: Bool = UserDefaults.standard.bool(forKey: "lingo.editor.autoTranslate") {
        didSet {
            UserDefaults.standard.set(autoTranslate, forKey: "lingo.editor.autoTranslate")
            if autoTranslate { scheduleAutoTranslate() } else { debounceTask?.cancel() }
        }
    }
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var error: String?
    private var task: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var requestID = UUID()
    private var previousTargetCode: String?

    func example() {
        debounceTask?.cancel()
        source = mode == .read ? "A more open world builds a brighter future." : "这个项目进展顺利，我们下周见。"
        output = ""; error = nil; message = "已填入示例，点击「翻译」查看结果。"
    }

    func load(source: String, output: String) {
        debounceTask?.cancel()
        self.source = source
        self.output = output
        self.error = nil
        self.message = ""
    }

    func scheduleAutoTranslate() {
        debounceTask?.cancel()
        guard autoTranslate else { return }
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(750))
            guard let self, !Task.isCancelled, self.autoTranslate else { return }
            self.start()
        }
    }

    func swapAndToggleLanguage() {
        let trimmedOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutput.isEmpty, !busy else { return }
        debounceTask?.cancel()
        let settings = AppSettings.shared
        let currentCode = mode == .read ? settings.targetLanguageCode : settings.writingLanguageCode
        let nextCode: String
        if currentCode.hasPrefix("zh") {
            nextCode = (previousTargetCode != nil && !previousTargetCode!.hasPrefix("zh")) ? previousTargetCode! : "en"
        } else {
            nextCode = (previousTargetCode != nil && previousTargetCode!.hasPrefix("zh")) ? previousTargetCode! : "zh-Hans"
        }
        previousTargetCode = currentCode
        if mode == .read { settings.targetLanguageCode = nextCode } else { settings.writingLanguageCode = nextCode }
        source = trimmedOutput
        output = ""
        error = nil
        start()
    }

    func start() {
        debounceTask?.cancel()
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        let settings = AppSettings.shared
        let target = TargetLanguage.find(mode == .read ? settings.targetLanguageCode : settings.writingLanguageCode) ?? settings.targetLanguage
        let config = settings.providerConfig, provider = settings.providerID, fallback = settings.fallbackToApple
        let mode = mode, tone = tone
        let id = UUID(); requestID = id
        busy = true; error = nil; message = "正在翻译…"; output = ""
        task = Task {
            do {
                let result: String
                if mode == .write && tone != .natural {
                    result = try await OpenAICompatibleProvider().compose(text, tone: tone, target: target, config: config)
                } else {
                    result = try await TranslateRouter.translate(texts: [text], source: nil, target: target,
                        preferred: provider, fallbackToApple: fallback, config: config).texts.first ?? ""
                }
                guard requestID == id, !Task.isCancelled else { return }
                output = result; message = "翻译完成 · \(target.name)"; busy = false
                TranslationHistoryStore.shared.record(
                    source: text,
                    translation: result,
                    targetLanguageName: target.name,
                    origin: mode == .read ? "工作台" : "写作"
                )
            } catch {
                guard requestID == id, !Task.isCancelled else { return }
                self.error = error.localizedDescription; message = "翻译未完成，可修改设置后重试。"; busy = false
            }
        }
    }

    func cancel() { debounceTask?.cancel(); requestID = UUID(); task?.cancel(); task = nil; busy = false; message = "已取消，输入内容已保留。" }
    func copy() {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(output, forType: .string)
        message = "译文已复制。"
    }
}

struct TextWorkspacePane: View {
    @ObservedObject private var model = TextWorkspaceModel.shared
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var state: AppState

    private var target: Binding<String> {
        model.mode == .read ? $settings.targetLanguageCode : $settings.writingLanguageCode
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WorkspaceHeading(
                    eyebrow: "READ & WRITE",
                    title: "阅读与写作",
                    subtitle: "在工作台直接翻译或按语气改写文本；切换左侧导航会保留输入与结果。"
                )

                HStack(spacing: 12) {
                    Picker("场景", selection: $model.mode) {
                        Text("阅读翻译").tag(TextWorkspaceModel.Mode.read)
                        Text("写作翻译").tag(TextWorkspaceModel.Mode.write)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                    .disabled(model.busy)

                    if model.mode == .write {
                        Picker("语气", selection: $model.tone) {
                            ForEach(InputComposerController.Tone.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .frame(width: 170)
                        .disabled(model.busy)
                    }

                    Toggle("自动翻译", isOn: $model.autoTranslate)
                        .toggleStyle(.switch)
                        .controlSize(.small)

                    Spacer()

                    Button {
                        model.swapAndToggleLanguage()
                    } label: {
                        Image(systemName: "arrow.left.arrow.right")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busy)
                    .help("将译文互换至原文并切换目标语言")

                    Picker("翻译成", selection: target) {
                        ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                    }
                    .frame(width: 195)
                    .disabled(model.busy)
                }

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("原文").font(.headline)
                            Spacer()
                            Button("填入示例") { model.example() }
                                .buttonStyle(.borderless)
                                .disabled(model.busy)
                        }
                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $model.source)
                                .font(.body)
                                .scrollContentBackground(.hidden)
                                .padding(8)
                                .disabled(model.busy)
                                .onChange(of: model.source) { _, _ in
                                    model.scheduleAutoTranslate()
                                }
                            if model.source.isEmpty {
                                Text(model.mode == .read ? "输入或粘贴需要阅读的外语…" : "写下你想表达的内容…")
                                    .font(.body)
                                    .foregroundStyle(.tertiary)
                                    .padding(13)
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(height: 220)
                        .background(LingoTheme.textSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(LingoTheme.hairline.opacity(0.65), lineWidth: 1)
                        )

                        HStack {
                            Text("\(model.source.count) 字")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Spacer()
                            Button("清空") { model.source = ""; model.output = "" }
                                .buttonStyle(.borderless)
                                .disabled(model.busy || (model.source.isEmpty && model.output.isEmpty))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .lingoCard()

                    VStack(alignment: .leading, spacing: 10) {
                        Text("译文")
                            .font(.headline)
                            .frame(height: 22, alignment: .leading)

                        ScrollView {
                            if model.busy {
                                VStack(spacing: 10) {
                                    ProgressView()
                                    Text("正在处理，请稍候…")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.top, 70)
                            } else {
                                Text(model.output.isEmpty ? "翻译结果将显示在这里。" : model.output)
                                    .foregroundStyle(model.output.isEmpty ? .tertiary : .primary)
                                    .font(.body)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                            }
                        }
                        .frame(height: 220)
                        .background(LingoTheme.textSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(LingoTheme.hairline.opacity(0.65), lineWidth: 1)
                        )

                        HStack(spacing: 8) {
                            CopyActionButton(title: "复制译文", style: .bordered, font: .callout) { model.output }
                                .disabled(model.output.isEmpty || model.busy)
                            Button("填入原文继续处理") {
                                model.source = model.output
                                model.output = ""
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.output.isEmpty || model.busy)
                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .lingoCard()
                }

                HStack {
                    if !model.message.isEmpty {
                        Text(model.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.busy {
                        Button("取消") { model.cancel() }
                            .buttonStyle(.bordered)
                    }
                    Button(model.busy ? "翻译中…" : "翻译") { model.start() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(model.busy || model.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let error = model.error {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.callout)
                            .textSelection(.enabled)
                        Spacer()
                        Button("打开后端设置") {
                            state.settingsTab = .backend
                            state.mainPane = .settings
                        }
                        .buttonStyle(.bordered)
                    }
                    .lingoCard()
                }

                HStack(spacing: 16) {
                    Label("划词翻译 / 替换：\(settings.hotkeyPanel.displayString)", systemImage: "cursorarrow")
                    Label("输入框翻译：⌥Enter", systemImage: "square.and.pencil")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }
}
