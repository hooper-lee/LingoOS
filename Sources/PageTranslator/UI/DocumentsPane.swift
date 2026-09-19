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
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                WorkspaceHeading(eyebrow: "DOCUMENT TRANSLATION", title: "让语言，跟上你的工作。", subtitle: "WPS 文档可准备当前可见页，像网页一样悬停阅读或查看整页译文。")
                VStack(alignment: .leading, spacing: 14) {
                    Label("当前文档", systemImage: "scope").font(.headline)
                    Text(target.kind == .document ? target.contextTitle : "先在 Word、WPS、预览等应用中打开文档。")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    HStack {
                        Button("翻译当前可见页", action: LingoActions.contextualTranslation).buttonStyle(.borderedProminent)
                        Button("翻译选中文字", action: LingoActions.selectionTranslation)
                        Button("总结当前文档", action: LingoActions.contextualSummary)
                    }.disabled(target.kind != .document)
                    Text("Office 阅读控制条支持目标语言、悬停、当前页翻译和总结。需要编辑时再选中文字，预览并确认替换或插入。")
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).lingoCard()
                Text("导出整份译本（可选）").font(.headline)
                VStack(spacing: 18) {
                    Image(systemName: "doc.text.below.ecg").font(.system(size: 46, weight: .light)).foregroundStyle(LingoTheme.accent)
                    Text(selected?.lastPathComponent ?? "选择需要导出的文件").font(.headline)
                    Text("DOCX · XLSX · PPTX · PDF · TXT").font(.system(size: 11)).tracking(2).foregroundStyle(.secondary)
                    HStack {
                        Button("选择文件") { choose() }.disabled(running)
                        if selected != nil { Button("导出整份译本") { documentTask = Task { await translate() } }.buttonStyle(.borderedProminent).disabled(running) }
                    }
                    Picker("目标语言", selection: $settings.targetLanguageCode) {
                        ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                    }.frame(width: 250).disabled(running)
                }.frame(maxWidth: .infinity).padding(.vertical, 30).lingoCard()
                if running {
                    HStack { ProgressView().controlSize(.small); Text(progress); Spacer(); Button("取消") { documentTask?.cancel() } }
                }
                if let error { Text(error).font(.callout).foregroundStyle(.orange).textSelection(.enabled) }
                if let output {
                    HStack {
                        Label(output.lastPathComponent, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Spacer()
                        Button("打开文件") { NSWorkspace.shared.open(output) }
                        Button("在 Finder 中查看") { NSWorkspace.shared.activateFileViewerSelecting([output]) }
                    }.lingoCard()
                }
                VStack(alignment: .leading, spacing: 12) {
                    Label("Office：翻译文字，保留工作簿、段落与幻灯片结构。", systemImage: "checkmark.circle")
                    Label("PDF：保留原始页面，并按原坐标生成版式译文页；扫描页会自动 OCR 并附译文。", systemImage: "text.alignleft")
                    Label("受密码保护且无法读取文字的 PDF，需要先解除密码保护。", systemImage: "lock")
                    Label("选区替换与插入由原应用保存，可使用原应用的 ⌘Z 撤销。", systemImage: "square.and.pencil")
                }.font(.system(size: 12)).foregroundStyle(.secondary)
            }.padding(28)
        }.onDisappear { if running { documentTask?.cancel() } }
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
