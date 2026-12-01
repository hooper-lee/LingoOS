import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct DocumentsPane: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var target = TargetMonitor.shared
    @State private var selected: URL?
    @State private var running = false
    @State private var progress = ""
    @State private var output: URL?
    @State private var error: String?
    @State private var documentTask: Task<Void, Never>?
    @State private var isDropTargeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                WorkspaceHeading(
                    eyebrow: "DOCUMENT TRANSLATION",
                    title: "文件翻译",
                    subtitle: "WPS 文档可对当前可见页进行悬停或整页阅读，也支持导出独立译本。"
                )

                VStack(alignment: .leading, spacing: 12) {
                    Label("当前文档", systemImage: "scope").font(.headline)
                    Text(target.kind == .document ? target.contextTitle : "先在 Word、WPS、预览等应用中打开文档。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Button("翻译当前可见页", action: LingoActions.contextualTranslation)
                            .buttonStyle(.borderedProminent)
                        Button("翻译选中文字", action: LingoActions.selectionTranslation)
                            .buttonStyle(.bordered)
                        Button("总结当前文档", action: LingoActions.contextualSummary)
                            .buttonStyle(.bordered)
                    }
                    .disabled(target.kind != .document)
                    Text("Office 阅读控制条支持目标语言切换、悬停、当前页翻译与总结；需要写回时再选中文字确认。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .lingoCard()

                VStack(spacing: 14) {
                    Image(systemName: "doc.text.below.ecg")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(Color.accentColor)
                    Text(selected?.lastPathComponent ?? "选择或拖入需要导出的文件")
                        .font(.headline)
                    Text("DOCX · XLSX · PPTX · PDF · TXT")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button("选择文件…") { choose() }
                            .buttonStyle(.bordered)
                            .disabled(running)
                        if selected != nil {
                            Button("导出整份译本") { documentTask = Task { await translate() } }
                                .buttonStyle(.borderedProminent)
                                .disabled(running)
                        }
                    }
                    Picker("目标语言", selection: $settings.targetLanguageCode) {
                        ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                    }
                    .frame(width: 240)
                    .disabled(running)
                }
                .frame(maxWidth: .infinity)
                .lingoCard(padding: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .opacity(isDropTargeted ? 1 : 0)
                )
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDrop(providers)
                }

                if running {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(progress).font(.callout)
                        Spacer()
                        Button("取消") { documentTask?.cancel() }
                            .buttonStyle(.bordered)
                    }
                    .lingoCard()
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                        .lingoCard()
                }

                if let output {
                    HStack {
                        Label(output.lastPathComponent, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Button("打开文件") { NSWorkspace.shared.open(output) }
                            .buttonStyle(.borderedProminent)
                        Button("在 Finder 中查看") { NSWorkspace.shared.activateFileViewerSelecting([output]) }
                            .buttonStyle(.bordered)
                    }
                    .lingoCard()
                }

                VStack(alignment: .leading, spacing: 8) {
                    Label("Office：翻译文字，保留工作簿、段落与幻灯片结构。", systemImage: "checkmark.circle")
                    Label("PDF：保留原始页面，并按原坐标生成版式译文页；扫描页会自动 OCR 并附译文。", systemImage: "text.alignleft")
                    Label("受密码保护且无法读取文字的 PDF，需要先解除密码保护。", systemImage: "lock")
                    Label("选区替换与插入由原应用保存，可使用原应用的 ⌘Z 撤销。", systemImage: "square.and.pencil")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .onDisappear { if running { documentTask?.cancel() } }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !running, let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else {
                url = item as? URL
            }
            guard let url else { return }
            let ext = url.pathExtension.lowercased()
            let supported = ["docx", "xlsx", "pptx", "pdf", "txt"]
            Task { @MainActor in
                if supported.contains(ext) {
                    selected = url
                    output = nil
                    error = nil
                } else {
                    error = "暂不支持「.\(ext)」格式，请拖入 DOCX、XLSX、PPTX、PDF 或 TXT 文件。"
                }
            }
        }
        return true
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["docx", "xlsx", "pptx", "pdf", "txt"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK { selected = panel.url; output = nil; error = nil }
    }

    private func translate() async {
        guard let selected else { return }
        running = true; error = nil; output = nil; progress = "正在读取文档…"
        defer { running = false }
        let config = settings.providerConfig, target = settings.targetLanguage, source = settings.sourceLanguage
        let preferred = settings.providerID, fallback = settings.fallbackToApple
        do {
            let ext = selected.pathExtension.lowercased()
            let translate: ([String]) async throws -> [String] = { texts in
                try Task.checkCancellation()
                progress = "正在翻译 \(texts.count) 段文字…"
                let result = try await TranslateRouter.translate(texts: texts, source: source, target: target,
                    preferred: preferred, fallbackToApple: fallback, config: config)
                try Task.checkCancellation()
                return result.texts
            }
            if ["docx", "xlsx", "pptx"].contains(ext) {
                let written = try await OfficeRewriter.translatedCopy(path: selected.path, ext: ext,
                    languageSuffix: target.code, inPlace: false, translate: translate)
                output = written.url
            } else if ext == "pdf" {
                output = try await PDFTranslationExporter.export(path: selected.path, languageSuffix: target.code,
                    translate: translate, progress: { completed, total in
                        progress = "正在翻译 PDF · \(completed) / \(total) 段"
                    })
            } else {
                let texts = try DocumentCapture.extractBlocks(path: selected.path, ext: ext, maxBlocks: 10000)
                guard !texts.isEmpty else { throw CaptureError.emptyContent(selected.lastPathComponent) }
                let results = try await translate(texts)
                let content = zip(texts, results).map { $0 + "\n" + $1 }.joined(separator: "\n\n")
                let url = selected.deletingPathExtension().appendingPathExtension(target.code + "-" + UUID().uuidString.prefix(6) + ".txt")
                try content.write(to: url, atomically: true, encoding: .utf8)
                output = url
            }
        } catch is CancellationError { error = "已取消翻译。" }
        catch { self.error = error.localizedDescription }
    }
}
