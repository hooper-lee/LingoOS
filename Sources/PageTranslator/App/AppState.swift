import Foundation
import AppKit
import SwiftUI

/// What the user asked for. Drives which capture path and which UI feedback we use.
enum RunMode: Sendable {
    /// Grab the page, translate, show the floating panel.
    case panel
    /// Same, but force the screenshot+OCR path.
    case panelOCR
    /// Grab the page and write the translations back into the live DOM.
    case inject
    /// Undo a previous injection.
    case restore
    /// Re-translate whatever is already in memory (e.g. after changing the target language).
    case retranslate
    /// Reading mode: distil the page into a summary (shown in the app window).
    case summarize
    /// Office files: write a translated COPY of the file with original formatting preserved
    /// and open it in WPS/Word/Excel. The extracted in-app view remains available separately.
    case officeCopy
    /// Same as officeCopy but rewrites the ORIGINAL file (no extra files at all).
    case officeInPlace
    /// Undo the most recent in-place rewrite using the sources captured before it.
    case officeRollback
    /// The default action: translate IN the web page when the target is a scriptable browser
    /// (immersive, no window switch); otherwise fall back to the app window.
    case smart
}

/// Single source of truth for the UI.
@MainActor
final class AppState: ObservableObject {

    static let shared = AppState()

    enum Phase: Equatable {
        case idle
        case capturing
        case translating(Double)
        case ready
        case failed
    }

    // MARK: - Published state

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var page: CapturedPage?
    @Published private(set) var translations: [String] = []
    @Published private(set) var sourceDetected: TargetLanguage?
    @Published private(set) var providerUsed: ProviderID = .openAI
    @Published var notes: [String] = []
    @Published var contextError: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var injectedOnURL: String?
    @Published private(set) var lastDuration: TimeInterval?
    @Published private(set) var busy = false
    /// Chunk-level translation progress (0…1) and a human label like "第 2/3 块".
    @Published private(set) var progressFraction: Double = 0
    @Published private(set) var progressLabel: String = ""
    @Published private(set) var runStartedAt: Date?
    /// Set when the user closes the main window while a run is in flight; suppresses the
    /// "translation finished -> reopen window" bounce (which also stole the capsule back).
    var userClosedWindowDuringRun = false
    /// True once the CURRENT run has opened the main window. Closing a STALE window from a
    /// previous run must not suppress this run's auto-open (the reported bug).
    var windowOpenedByCurrentRun = false

    /// Which detail pane the main window shows.
    enum MainPane: String, CaseIterable, Identifiable, Hashable {
        case home
        case editor
        case screen
        case translate
        case websites
        case documents
        case live
        case ai
        case settings
        var id: String { rawValue }
        var title: String {
            switch self {
            case .home: return "工作台"
            case .editor: return "阅读与写作"
            case .screen: return "屏幕与应用"
            case .websites: return "网页翻译"
            case .documents: return "文件翻译"
            case .live: return "实时字幕"
            case .translate: return "页面结果"
            case .ai: return "AI 助手"
            case .settings: return "设置"
            }
        }
        var icon: String {
            switch self {
            case .home: return "square.grid.2x2"
            case .editor: return "character.cursor.ibeam"
            case .screen: return "macwindow"
            case .websites: return "globe"
            case .documents: return "doc.text"
            case .live: return "waveform"
            case .translate: return "character.bubble"
            case .ai: return "sparkles"
            case .settings: return "gearshape"
            }
        }
    }
    @Published var mainPane: MainPane = .home

    enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
        case general = "通用"
        case backend = "翻译后端"
        case capture = "抓取"
        case hotkeys = "快捷键"
        case permissions = "权限与关于"
        var id: String { rawValue }
    }
    @Published var settingsTab: SettingsTab = .general

    /// What the primary action does on web pages: full translation (in-page) or a distilled
    /// summary (app window).
    enum ReadingMode: String, CaseIterable, Identifiable {
        case translate
        case summarize
        var id: String { rawValue }
        var title: String { self == .translate ? "翻译" : "总结" }
        var icon: String { self == .translate ? "character.bubble" : "text.alignleft" }
    }
    @Published var readingMode: ReadingMode = .translate
    /// Capsule two-state UI; persisted so the user's preference survives relaunches.
    @Published var capsuleExpanded: Bool = UserDefaults.standard.bool(forKey: "pt.capsuleExpanded") {
        didSet { UserDefaults.standard.set(capsuleExpanded, forKey: "pt.capsuleExpanded") }
    }
    @Published var showOnboarding: Bool = false

    /// Structured summary produced by reading mode; shown in the main window instead of the
    /// paragraph list.
    @Published private(set) var summary: String?
    @Published private(set) var summaryConversation: SelectionCardModel?
    /// Sources of the last in-place Office rewrite, kept in memory for rollback.
    private var lastInPlace: (path: String, ext: String, sources: [String])?

    /// How the results list presents content.
    enum ViewMode: String, CaseIterable, Identifiable {
        case bilingual = "对照"
        case translationOnly = "译文"
        case sourceOnly = "原文"
        var id: String { rawValue }
    }
    @Published var viewMode: ViewMode = .bilingual

    let settings = AppSettings.shared

    private var currentTask: Task<Void, Never>?
    private var presentsInCapsule = false
    private var capsuleToken: UUID?
    private var runID = UUID()

    // MARK: - Entry point

    func run(_ mode: RunMode, inCapsule: Bool = false) {
        currentTask?.cancel()
        QuickActionStatus.shared.cancel(capsuleToken)
        let id = UUID(); runID = id
        presentsInCapsule = inCapsule
        let operation = mode == .summarize ? "总结当前内容" : mode == .restore ? "还原当前网页" : "翻译当前内容"
        capsuleToken = inCapsule ? QuickActionStatus.shared.begin(operation, detail: "正在读取当前窗口…") : nil
        if mode == .smart { injectedOnURL = nil }
        // Leave the previous "done" state SYNCHRONOUSLY, before any task scheduling, so the
        // capsule/banner never keeps showing the last result while a new run starts.
        busy = true
        errorMessage = nil
        phase = .capturing
        runStartedAt = Date()
        progressFraction = 0
        progressLabel = ""
        userClosedWindowDuringRun = false
        windowOpenedByCurrentRun = false
        currentTask = Task { [weak self] in
            guard let self else { return }
            do {
                switch mode {
                case .panel:            try await self.translatePage(forceKind: nil)
                case .panelOCR:         try await self.translatePage(forceKind: .ocr)
                case .inject:           try await self.injectBilingual()
                case .restore:          try await self.restorePage()
                case .retranslate:      try await self.retranslate()
                case .smart:            try await self.smartTranslate()
                case .summarize:        try await self.summarizePage()
                case .officeCopy:       try await self.officeCopyFlow(inPlace: false)
                case .officeInPlace:    try await self.officeCopyFlow(inPlace: true)
                case .officeRollback:   try await self.officeRollback()
                }
                try Task.checkCancellation()
                guard self.runID == id else { return }
                if inCapsule { self.publishCapsuleResult(mode: mode) }
            } catch is CancellationError {
                guard self.runID == id else { return }
                self.busy = false; self.phase = .idle
                QuickActionStatus.shared.cancel(self.capsuleToken)
                Log.info("run CANCELLED (mode=\(mode))")
            } catch {
                guard self.runID == id else { return }
                self.fail(error)
                if inCapsule, let token = self.capsuleToken {
                    QuickActionStatus.shared.fail(token, message: error.localizedDescription)
                    self.capsuleExpanded = true
                    CapsuleController.shared.sync()
                } else { MainWindowController.shared.show(pane: .translate) }
            }
        }
    }

    func cancel() {
        runID = UUID()
        QuickActionStatus.shared.cancel(capsuleToken)
        currentTask?.cancel()
        currentTask = nil
        busy = false
        if phase != .ready { phase = .idle }
    }

    // MARK: - Panel flow

    private func translatePage(forceKind: CaptureKind?) async throws {
        Log.info("translatePage START force=\(forceKind?.rawValue ?? "auto")")
        begin()
        phase = .capturing
        notes = []
        errorMessage = nil

        summary = nil
        summaryConversation = nil
        readingMode = .translate
        let started = Date()
        let maxBlocks = settings.maxBlocks
        let preference = settings.capturePreference

        // If the user triggered this from inside our own window, we are the frontmost app and
        // OCR/AX would capture our UI. Tuck the window away for the duration of the capture.
        let weWereFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
        if weWereFront { MainWindowController.shared.orderOutForCapture() }
        defer { if weWereFront && !presentsInCapsule { MainWindowController.shared.orderInAfterCapture() } }

        let captured = try await CaptureRouter.capture(preference: preference,
                                                       maxBlocks: maxBlocks,
                                                       force: forceKind)
        guard !captured.isEmpty else { throw CaptureError.emptyContent(captured.appName) }

        try Task.checkCancellation()
        // Respect the per-page character budget so a 500-page doc doesn't blow up.
        var capped = Self.applyCharacterBudget(captured, maxChars: settings.maxChars)
        capped = capped.consolidatingShortBlocks()
        page = capped
        translations = []

        try Task.checkCancellation()
        phase = .translating(0)

        let config = settings.providerConfig
        let preferred = settings.providerID
        let source = settings.sourceLanguage ?? LanguageDetector.fromHTMLLang(capped.detectedLanguage)
        let target = settings.targetLanguage
        let fallback = settings.fallbackToApple

        let result = try await TranslateRouter.translate(
            texts: capped.texts,
            source: source,
            target: target,
            preferred: preferred,
            fallbackToApple: fallback,
            config: config
        )

        try Task.checkCancellation()
        translations = result.texts
        sourceDetected = result.sourceDetected ?? source
        providerUsed = result.providerUsed
        notes = result.notes + Self.buildNotes(page: capped)
        lastDuration = Date().timeIntervalSince(started)
        finish()

        if !presentsInCapsule, settings.showPanelAutomatically, !userClosedWindowDuringRun {
            MainWindowController.shared.show(pane: .translate)
            windowOpenedByCurrentRun = true
        }
    }

    private func retranslate() async throws {
        guard let page else {
            try await translatePage(forceKind: nil)
            return
        }
        begin()
        notes = []
        errorMessage = nil
        phase = .translating(0)

        let started = Date()
        let result = try await TranslateRouter.translate(
            texts: page.texts,
            source: settings.sourceLanguage ?? LanguageDetector.fromHTMLLang(page.detectedLanguage),
            target: settings.targetLanguage,
            preferred: settings.providerID,
            fallbackToApple: settings.fallbackToApple,
            config: settings.providerConfig
        )
        try Task.checkCancellation()
        translations = result.texts
        sourceDetected = result.sourceDetected
        providerUsed = result.providerUsed
        notes = result.notes + Self.buildNotes(page: page)
        lastDuration = Date().timeIntervalSince(started)
        finish()
    }

    /// Web page -> translate inside the page itself (no window). Anything else -> app window.
    /// If the browser exists but its JavaScript-from-Apple-Events switch is off, injection fails
    /// fast and we degrade to the app window with an explanatory note.
    private func smartTranslate() async throws {
        if readingMode == .summarize {
            try await summarizePage()
            return
        }
        let browser = CaptureRouter.targetBrowser()
        Log.info("smart: front=\(CaptureRouter.frontApp()?.name ?? "-") targetBrowser=\(browser?.displayName ?? "nil")")
        guard browser != nil else {
            try await translatePage(forceKind: nil)
            return
        }
        do {
            try await injectBilingual()
        } catch let error as CaptureError {
            Log.info("smart inject failed: \(error.localizedDescription.prefix(100))")
            // Any reason the page cannot be translated in-place degrades to the extracted view
            // with an explicit explanation, instead of a bare error or a silent switch.
            var note = ""
            switch error {
            case .javascriptFromAppleEventsDisabled:
                throw error
            case .emptyContent(let name):
                note = "「\(name)」这个页面的正文在画布/虚拟层中（如飞书文档、Notion），无法网页直出，已改为抽取显示。"
            case .providerUnavailable(let detail):
                note = "网页直出不可用：\(detail) 已改为抽取显示。"
            default:
                throw error
            }
            try await translatePage(forceKind: nil)
            notes.insert(note, at: 0)
        }
    }

    /// Reading mode: capture the page and distil it into a structured summary shown in the
    /// main window (never injected into the page).
    private func summarizePage() async throws {
        begin()
        readingMode = .summarize
        summary = nil
        summaryConversation = nil
        notes = []
        errorMessage = nil
        let started = Date()

        let weWereFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
        if weWereFront { MainWindowController.shared.orderOutForCapture() }
        defer { if weWereFront && !presentsInCapsule { MainWindowController.shared.orderInAfterCapture() } }

        phase = .capturing
        let captured: CapturedPage
        if let profile = CaptureRouter.targetBrowser() {
            do {
                captured = try await BrowserScriptCapture(profile: profile)
                    .capture(maxBlocks: settings.maxBlocks)
            } catch {
                captured = try await CaptureRouter.capture(preference: settings.capturePreference,
                                                           maxBlocks: settings.maxBlocks,
                                                           force: nil)
            }
        } else {
            captured = try await CaptureRouter.capture(preference: settings.capturePreference,
                                                       maxBlocks: settings.maxBlocks,
                                                       force: nil)
        }
        guard !captured.isEmpty else { throw CaptureError.emptyContent(captured.appName) }
        try Task.checkCancellation()
        let capped = Self.applyCharacterBudget(captured, maxChars: settings.maxChars)
        page = capped

        phase = .translating(0)
        let language = TargetLanguage.find(settings.summaryLanguageCode)
            ?? TargetLanguage.catalog.first { $0.code == "zh-Hans" }
            ?? TargetLanguage.catalog[0]
        let text = capped.texts.joined(separator: "\n")
        let result = try await OpenAICompatibleProvider()
            .summarize(text, into: language, config: settings.providerConfig)
        try Task.checkCancellation()
        summary = captured.kind == .document ? "基于已保存文件中读取的 \(capped.blocks.count) 段内容生成；长文可能未覆盖全文。\n\n" + result : result
        if let summary {
            summaryConversation = SelectionCardController.shared.prepareCompletedSummary(
                source: text, answer: summary,
                description: (captured.title.isEmpty ? captured.appName : captured.title) + " · 总结")
        }
        Log.info("summarize finish: chars=\(summary?.count ?? 0) blocks=\(captured.blocks.count)")
        lastDuration = Date().timeIntervalSince(started)
        finish()
        if !presentsInCapsule, settings.showPanelAutomatically, !userClosedWindowDuringRun {
            MainWindowController.shared.show(pane: .translate)
            windowOpenedByCurrentRun = true
        }
    }

    private static func translateGroup(_ group: [String],
                                       source: TargetLanguage?,
                                       target: TargetLanguage,
                                       preferred: ProviderID,
                                       fallback: Bool,
                                       config: ProviderConfig) async throws -> [String] {
        let result = try await TranslateRouter.translate(texts: group,
                                                         source: source,
                                                         target: target,
                                                         preferred: preferred,
                                                         fallbackToApple: fallback,
                                                         config: config)
        return result.texts
    }

    /// Produces `<name>.<lang>.<ext>` next to the original with text replaced in place,
    /// then opens it with the default Office app.
    private func officeCopyFlow(inPlace: Bool) async throws {
        begin()
        summary = nil
        summaryConversation = nil
        notes = []
        errorMessage = nil
        let started = Date()
        phase = .capturing

        guard let front = CaptureRouter.frontApp(),
              let path = await DocumentCapture.resolvePath(frontBundleID: front.bundleID) else {
            throw CaptureError.providerUnavailable("当前前台没有可识别的文档（docx/pptx/xlsx/pdf）。")
        }
        let ext = (path as NSString).pathExtension.lowercased()
        page = CapturedPage(kind: .document, appName: front.name, appBundleID: front.bundleID,
                            title: (path as NSString).lastPathComponent, url: path)

        phase = .translating(0)
        let target = settings.targetLanguage
        let source = settings.sourceLanguage
        let preferred = settings.providerID
        let config = settings.providerConfig
        let fallback = settings.fallbackToApple

        if ext == "pdf" {
            guard !inPlace else { throw CaptureError.providerUnavailable("PDF 不支持直接覆盖原文件，请使用“导出整份译本”。") }
            let url = try await PDFTranslationExporter.export(path: path, languageSuffix: target.code, translate: { texts in
                try await Self.translateGroup(texts, source: source, target: target, preferred: preferred,
                                              fallback: fallback, config: config)
            }, progress: { completed, total in
                self.progressFraction = total == 0 ? 0 : Double(completed) / Double(total)
                self.progressLabel = "\(completed) / \(total) 段"
            })
            notes = ["已导出整份双语 PDF：\(url.lastPathComponent)。每个原始页面后紧跟保留原版式的译文页；扫描页会附加纯文本译文页。原文件未改动。"]
            lastDuration = Date().timeIntervalSince(started)
            finish()
            if !presentsInCapsule { MainWindowController.shared.show(pane: .translate); windowOpenedByCurrentRun = true }
            return
        }

        let written = try await OfficeRewriter.translatedCopy(path: path, ext: ext,
                                                          languageSuffix: target.code,
                                                          inPlace: inPlace) { texts in
            // Small groups + a retry when too much comes back unchanged: long CJK paragraphs
            // used to make the model wrap lines, mis-aligning the numbered protocol and leaving
            // whole sections in the source language.
            var out: [String] = []
            out.reserveCapacity(texts.count)
            let groupSize = 16
            var index = 0
            while index < texts.count {
                let group = Array(texts[index..<min(index + groupSize, texts.count)])
                index += groupSize
                var translated = try await Self.translateGroup(group, source: source, target: target,
                                                               preferred: preferred, fallback: fallback, config: config)
                // Repair pass: paragraphs that came back byte-identical to the source were almost
                // certainly lost by the numbered protocol, not genuinely untranslatable. Re-request
                // just those until they change or we give up after two attempts.
                for _ in 0..<2 {
                    var bad: [Int] = []
                    for (i, (src, dst)) in zip(group, translated).enumerated() where src == dst {
                        bad.append(i)
                    }
                    if bad.isEmpty { break }
                    Log.info("office repair: \(bad.count)/\(group.count) unchanged, re-requesting")
                    let sub = bad.map { group[$0] }
                    let subTranslated = try await Self.translateGroup(sub, source: source, target: target,
                                                                      preferred: preferred, fallback: fallback,
                                                                      config: config)
                    for (k, i) in bad.enumerated() where subTranslated[k] != group[i] {
                        translated[i] = subTranslated[k]
                    }
                }
                out.append(contentsOf: translated)
                self.progressFraction = Double(out.count) / Double(texts.count)
            }
            return out
        }
        if inPlace {
            lastInPlace = (path, ext, written.sources)
        }
        let url = written.url
        notes = [inPlace
            ? "已在原文件内完成替换：\(url.lastPathComponent)，并已重新打开。不产生任何新文件；需要还原点「回滚上一次替换」。"
            : "已导出整份译本：\(url.lastPathComponent)，并已用默认应用打开。原文件未改动。"]
        lastDuration = Date().timeIntervalSince(started)
        finish()
        if !presentsInCapsule {
            MainWindowController.shared.show(pane: .translate)
            windowOpenedByCurrentRun = true
        }
    }

    /// Restores the original text of the last in-place rewrite (no backup files involved).
    private func officeRollback() async throws {
        guard let last = lastInPlace else {
            throw CaptureError.providerUnavailable("没有可回滚的记录（本次启动内还未做过「写回原文件」）。")
        }
        begin()
        phase = .translating(0)
        let written = try await OfficeRewriter.translatedCopy(path: last.path,
                                                              ext: last.ext,
                                                              languageSuffix: "rollback",
                                                              inPlace: true,
                                                              replacement: last.sources) { $0 }
        lastInPlace = nil
        notes = ["已还原为替换前的原文：\(written.url.lastPathComponent)"]
        finish()
        if !presentsInCapsule {
            MainWindowController.shared.show(pane: .translate)
            windowOpenedByCurrentRun = true
        }
    }

    /// Whether a rollback is currently available (same document still the front one).
    var canRollback: Bool { lastInPlace != nil }

    // MARK: - In-page injection flow

    private func injectBilingual() async throws {
        begin()
        let targetLanguage = settings.targetLanguage
        notes = []
        errorMessage = nil

        guard let profile = CaptureRouter.targetBrowser() else {
            throw CaptureError.providerUnavailable("""
            「就地对照」需要一个可脚本化的浏览器（Chrome / Edge / Arc / Brave / Safari …）在运行。
            当前没有检测到。请先打开浏览器，或非浏览器内容改用 ⌥⌘T / ⌥⌘O。
            """)
        }

        phase = .capturing
        let started = Date()
        let capture = BrowserScriptCapture(profile: profile)
        var statusURL: String?
        let requestRunID = runID
        do {
            if let rawReopen = try? await capture.executeJavaScript(NativeDOM.reopenIfTranslated(target: targetLanguage.code, style: settings.injectStyle)),
               let reopenData = rawReopen.data(using: .utf8),
               let info = try? JSONSerialization.jsonObject(with: reopenData) as? [String: Any],
               info["reopened"] as? Bool == true {
                let count = info["count"] as? Int ?? 0
                WebSessionWatcher.shared.start(profile: profile)
                injectedOnURL = (info["url"] as? String) ?? injectedOnURL
                notes = ["已重新打开网页翻译控制条（保留已有 \(count) 段译文）"]
                lastDuration = Date().timeIntervalSince(started)
                finish()
                return
            }
            statusURL = try await capture.executeJavaScript(NativeDOM.prepare(ticket: capture.requestID, target: targetLanguage.code, style: settings.injectStyle))
            WebSessionWatcher.shared.start(profile: profile)
            var captured = try await capture.collectForInjection(maxBlocks: settings.maxBlocks)
            // The tab may still be loading (fresh navigation / SPA boot). One patient retry beats
            // telling the user "page is empty".
            if captured.isEmpty {
                try await Task.sleep(nanoseconds: 2_500_000_000)
                captured = try await capture.collectForInjection(maxBlocks: settings.maxBlocks)
            }
            if captured.isEmpty {
                try await Task.sleep(nanoseconds: 3_500_000_000)
                captured = try await capture.collectForInjection(maxBlocks: settings.maxBlocks)
            }
            guard !captured.isEmpty else { throw CaptureError.emptyContent(profile.displayName) }

            let capped = Self.applyCharacterBudget(captured, maxChars: settings.maxChars)
            page = capped

            try Task.checkCancellation()
            phase = .translating(0)

            var webConfig = settings.providerConfig
            if let rule = SiteRuleStore.rule(forURL: capped.url), !rule.glossary.isEmpty {
                webConfig.glossary = rule.glossary + "\n" + webConfig.glossary
            }
            let url = captured.url ?? ""
            _ = try await capture.executeJavaScript(NativeDOM.status("translating", text: "正在翻译 · \(capped.blocks.count) 段 → \(targetLanguage.name)",
                detail: "正在等待翻译服务返回，译文会直接显示在网页中", url: url, ticket: capture.requestID))
            let result = try await TranslateProgress.$requestSink.withValue({ [weak self] fraction, label in
                guard let self, self.runID == requestRunID, self.busy else { return }
                self.progressFraction = fraction; self.progressLabel = label
                _ = try? await capture.executeJavaScript(NativeDOM.status("translating", text: "正在翻译 · 已处理\(label)",
                    fraction: fraction, url: url, ticket: capture.requestID, progressOnly: true))
            }) {
                try await TranslateRouter.translate(
                    texts: capped.texts,
                    source: settings.sourceLanguage ?? LanguageDetector.fromHTMLLang(capped.detectedLanguage),
                    target: targetLanguage,
                    preferred: settings.providerID,
                    fallbackToApple: settings.fallbackToApple,
                    config: webConfig
                )
            }

            try Task.checkCancellation()
            translations = result.texts
            sourceDetected = result.sourceDetected
            providerUsed = result.providerUsed
            Log.info("inject: provider=\(result.providerUsed.rawValue) target=\(settings.targetLanguageCode) first=\(result.texts.first ?? "-")")

            try Task.checkCancellation()
            _ = try await capture.executeJavaScript(NativeDOM.status("applying", text: "正在显示译文…", url: url, ticket: capture.requestID))
            let applied = try await capture.applyTranslations(result.texts, style: settings.injectStyle, url: captured.url ?? "", targetLanguage: targetLanguage.code)
            WebSessionWatcher.shared.start(profile: profile)
            injectedOnURL = captured.url
            notes = ["已注入 \(applied) / \(capped.blocks.count) 段译文"] + result.notes
            lastDuration = Date().timeIntervalSince(started)
            finish()
        } catch {
            if let url = statusURL {
                let cancelled = error is CancellationError
                _ = try? await capture.executeJavaScript(NativeDOM.status(cancelled ? "cancelled" : "failed",
                    text: cancelled ? "翻译已取消" : "翻译失败", detail: cancelled ? "" : error.localizedDescription,
                    url: url, ticket: capture.requestID))
            }
            throw error
        }
    }

    private func restorePage() async throws {
        begin()
        defer { finish() }
        guard let profile = CaptureRouter.targetBrowser() else {
            throw CaptureError.providerUnavailable("没有检测到可脚本化的浏览器，无法还原。")
        }
        let capture = BrowserScriptCapture(profile: profile)
        WebSessionWatcher.shared.stop()
        _ = try? await capture.executeJavaScript(NativeDOM.restore)
        try await capture.restore()
        injectedOnURL = nil
        translations = []
        notes = ["已还原页面原文"]
    }

    private func publishCapsuleResult(mode: RunMode) {
        guard let token = capsuleToken else { return }
        let inPage = mode == .inject || (mode == .smart && injectedOnURL != nil)
        let title = mode == .summarize ? "当前内容总结" : "当前内容译文"
        let text: String
        if mode == .summarize { text = summary ?? "没有生成总结。" }
        else if inPage {
            if let note = notes.first, note.contains("重新打开网页翻译控制条") {
                text = "已重新打开网页翻译控制条（无需重新翻译）。\n" + (page?.title ?? "")
            } else {
                text = "已在原网页显示译文，可直接继续阅读和操作。\n" + (page?.title ?? "")
            }
        }
        else if mode == .restore || mode == .officeCopy { text = notes.joined(separator: "\n") }
        else { text = translations.joined(separator: "\n\n") }
        let detailText: String
        if mode == .summarize {
            detailText = "总结已生成 · 可随时查看浮层"
        } else if inPage {
            detailText = "译文已显示在原网页"
        } else if mode == .smart, let firstNote = notes.first, !firstNote.isEmpty {
            detailText = firstNote
        } else {
            detailText = "操作完成 · 点击结果查看"
        }
        QuickActionStatus.shared.finish(
            token,
            result: text,
            detail: detailText
        ) {
            if mode == .summarize, let card = self.summaryConversation {
                SelectionCardController.shared.showPreparedSummary(card, atScreenEdge: true)
            } else {
                ContextResultController.shared.show(title: title, text: text, atScreenEdge: false)
            }
        }
        if !inPage && mode != .restore && mode != .officeCopy {
            if capsuleExpanded {
                capsuleExpanded = false
                CapsuleController.shared.syncSize()
            }
            if mode == .summarize, let card = self.summaryConversation {
                SelectionCardController.shared.showPreparedSummary(card, atScreenEdge: true)
            } else {
                ContextResultController.shared.show(title: title, text: text, atScreenEdge: false)
            }
        }
    }

    // MARK: - Helpers

    private func begin() {
        busy = true
        errorMessage = nil
        phase = .capturing
        runStartedAt = Date()
        progressFraction = 0
        progressLabel = ""
        TranslateProgress.shared.setSink { [weak self] fraction, label in
            self?.progressFraction = fraction
            self?.progressLabel = label
        }
    }

    private func finish() {
        busy = false
        phase = .ready
        TranslateProgress.shared.clear()
    }

    private func fail(_ error: Error) {
        busy = false
        phase = .failed
        errorMessage = error.localizedDescription
        TranslateProgress.shared.clear()
        Log.error(error.localizedDescription)
    }

    static func applyCharacterBudget(_ page: CapturedPage, maxChars: Int) -> CapturedPage {
        guard maxChars > 0 else { return page }
        var running = 0
        var kept: [CapturedBlock] = []
        for block in page.blocks {
            running += block.text.count
            if running > maxChars { break }
            kept.append(block)
        }
        guard kept.count < page.blocks.count else { return page }
        var copy = page
        copy.blocks = kept
        copy.truncatedTotal += page.blocks.count - kept.count
        return copy
    }

    private static func buildNotes(page: CapturedPage) -> [String] {
        var notes: [String] = []
        if let warning = page.warning { notes.append(warning) }
        if page.truncatedTotal > 0 {
            notes.append("内容过长，已省略 \(page.truncatedTotal) 段（可在设置里调高上限）")
        }
        if page.partial && page.kind != .ocr {
            notes.append("仅抓到当前已渲染的部分，滚动页面后重新抓取可获得更多内容")
        }
        return notes
    }

    /// True when the user has moved to a different app/page since the last capture, i.e. the
    /// result on screen is stale and the live crosshair points somewhere else.
    var targetSwitched: Bool {
        guard let page else { return false }
        let liveApp = TargetMonitor.shared.appName
        guard !liveApp.isEmpty else { return false }
        if liveApp != page.appName { return true }
        let live = TargetMonitor.shared.windowTitle
        let done = page.title
        if !live.isEmpty, !done.isEmpty, live != done,
           !live.contains(done), !done.contains(live) { return true }
        return false
    }

    /// One-line status used by the capsule and exposed as the panel's accessibility label
    /// (which also makes the capsule state machine testable from outside).
    var capsuleStatusText: String {
        let app = page?.appName ?? CaptureRouter.frontApp()?.name ?? ""
        switch phase {
        case .idle:       return "空闲：翻译当前页面"
        case .capturing:  return "正在读取：\(app)"
        case .translating: return progressLabel.isEmpty ? "正在翻译：\(app)" : "正在翻译 · 已处理\(progressLabel)"
        case .failed:     return "失败：\(app)"
        case .ready:      return "已翻译 \(page?.blocks.count ?? 0) 段：\(app)"
        }
    }

    // MARK: - Copy helpers

    func copyTranslation() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translations.joined(separator: "\n\n"), forType: .string)
    }

    func copySource() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(page?.fullText ?? "", forType: .string)
    }

    func copyBilingual() {
        guard let page else { return }
        var out: [String] = []
        for (i, block) in page.blocks.enumerated() {
            let translation = i < translations.count ? translations[i] : ""
            out.append("\(block.text)\n\(translation)")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(out.joined(separator: "\n\n"), forType: .string)
    }
}
