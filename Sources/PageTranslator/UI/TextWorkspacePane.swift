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
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var error: String?
    private var task: Task<Void, Never>?
    private var requestID = UUID()

    func example() {
        source = mode == .read ? "A more open world builds a brighter future." : "这个项目进展顺利，我们下周见。"
        output = ""; error = nil; message = "已填入示例，点击翻译查看真实结果。"
    }
    func start() {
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
            } catch {
                guard requestID == id, !Task.isCancelled else { return }
                self.error = error.localizedDescription; message = "翻译未完成，可修改设置后重试。"; busy = false
            }
        }
    }
    func cancel() { requestID = UUID(); task?.cancel(); task = nil; busy = false; message = "已取消，输入内容已保留。" }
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
            VStack(alignment: .leading, spacing: 20) {
                WorkspaceHeading(eyebrow: "READ & WRITE", title: "从输入到结果，都在这里。", subtitle: "先在工作台完成一次翻译，再按需要使用跨应用快捷键。")
                HStack(spacing: 12) {
                    Picker("场景", selection: $model.mode) {
                        Text("阅读翻译").tag(TextWorkspaceModel.Mode.read)
                        Text("写作翻译").tag(TextWorkspaceModel.Mode.write)
                    }.pickerStyle(.segmented).frame(width: 220).disabled(model.busy)
                    Spacer()
                    Picker("翻译成", selection: target) {
                        ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                    }.frame(width: 210).disabled(model.busy)
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("1  输入内容").font(.headline)
                            Spacer()
                            Button("填入示例") { model.example() }.disabled(model.busy)
                        }
                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $model.source).font(.system(size: 14)).padding(6).disabled(model.busy)
                            if model.source.isEmpty {
                                Text(model.mode == .read ? "输入或粘贴需要阅读的外语…" : "写下你想表达的内容…")
                                    .font(.system(size: 13)).foregroundStyle(.tertiary).padding(12).allowsHitTesting(false)
                            }
                        }.frame(height: 215).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.1)))
                        HStack {
                            Text("\(model.source.count) 字").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("清空") { model.source = ""; model.output = "" }.disabled(model.busy)
                        }
                    }.frame(maxWidth: .infinity).lingoCard()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("3  查看与使用译文").font(.headline).frame(height: 22)
                        ScrollView {
                            if model.busy {
                                VStack(spacing: 12) { ProgressView(); Text("正在处理，请稍候…").font(.callout).foregroundStyle(.secondary) }
                                    .frame(maxWidth: .infinity).padding(.top, 65)
                            } else {
                                Text(model.output.isEmpty ? "翻译完成后，结果会显示在这里。" : model.output)
                                    .foregroundStyle(model.output.isEmpty ? .secondary : .primary)
                                    .font(.system(size: 14)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            }
                        }.frame(height: 215).background(LingoTheme.accent.opacity(0.03), in: RoundedRectangle(cornerRadius: 9))
                        HStack {
                            Button("复制译文") { model.copy() }
                            Button("替换左侧原文") { model.source = model.output; model.output = "" }
                        }.disabled(model.output.isEmpty || model.busy)
                    }.frame(maxWidth: .infinity).lingoCard()
                }
                HStack {
                    if model.mode == .write {
                        Picker("语气", selection: $model.tone) {
                            ForEach(InputComposerController.Tone.allCases) { Text($0.rawValue).tag($0) }
                        }.frame(width: 180).disabled(model.busy)
                    }
                    Text(model.message).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if model.busy { Button("取消") { model.cancel() } }
                    Button(model.busy ? "翻译中…" : "2  开始翻译") { model.start() }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(model.busy || model.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let error = model.error {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                        Button("打开语言与模型设置") { state.mainPane = .settings }
                    }.lingoCard()
                }
                VStack(alignment: .leading, spacing: 9) {
                    Label("在其他应用里使用", systemImage: "macwindow").font(.headline)
                    Text("划词 / 替换：在原应用选中文字 → 按 \(settings.hotkeyPanel.displayString) → 在浮层复制、替换或插入。")
                    Text("输入翻译：在原应用输入框写好内容 → 按 ⌥Enter → 选择语气 → 插入结果。")
                    Text("这些操作需要切到原应用；本页输入和结果在切换导航后仍会保留。")
                        .foregroundStyle(.secondary)
                }.font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).lingoCard()
            }.padding(26)
        }
    }
}
