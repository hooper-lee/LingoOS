import SwiftUI
import AppKit

/// The translation workspace: status, actions, results and diagnostics in one pane.
/// Merges what used to be split across the menu-bar popover and the floating panel.
struct TranslatePane: View {

    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var monitor = TargetMonitor.shared
    @State private var filter = ""

    var body: some View {
        VStack(spacing: 0) {
            statusBanner
                .padding(12)
            Divider()
            actionBar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !state.notes.isEmpty {
                Divider()
                notesFooter
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environmentObject(state)
        .environmentObject(settings)
    }

    // MARK: - Status

    private var statusBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: status.icon)
                .foregroundStyle(status.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.title).font(.callout.weight(.medium))
                if let detail = status.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(status.tint.opacity(0.10)))
    }

    private var status: (icon: String, tint: Color, title: String, detail: String?) {
        switch state.phase {
        case .idle:
            let live = monitor.windowTitle.isEmpty
                ? (monitor.appName.isEmpty ? "当前无前台应用" : "当前对准：\(monitor.appName)")
                : "当前对准：\(monitor.appName) · \(monitor.windowTitle)"
            return ("hand.tap", .secondary, "尚未翻译",
                    "\(live)　—　点击「翻译当前页面」或按 \(settings.hotkeyPanel.displayString) 开始")
        case .capturing:
            return ("arrow.down.doc", .accentColor, "正在抓取…", CaptureRouter.frontApp()?.name)
        case .translating:
            return ("character.bubble", .accentColor,
                    "正在翻译 \(state.page?.blocks.count ?? 0) 段 → \(settings.targetLanguage.name)",
                    "后端 \(settings.providerID.shortName)")
        case .failed:
            return ("exclamationmark.triangle.fill", .orange, "上一次失败了",
                    state.errorMessage?.split(separator: "\n").first.map(String.init))
        case .ready:
            guard let page = state.page else { return ("checkmark.circle", .green, "已完成", nil) }
            let seconds = state.lastDuration.map { String(format: "%.1fs", $0) } ?? ""
            if state.summary != nil {
                return ("text.alignleft", .accentColor,
                        "已总结 \(page.blocks.count) 段来源 · \(seconds)",
                        switchedHint ?? (page.title.isEmpty ? page.appName : page.title))
            }
            return ("checkmark.circle.fill", .green,
                    "已翻译 \(page.blocks.count) 段 · \(page.kind.displayName) · \(state.providerUsed.shortName) \(seconds)",
                    switchedHint ?? (page.title.isEmpty ? page.appName : page.title))
        }
    }

    // MARK: - Actions

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("", selection: $state.readingMode) {
                    ForEach(AppState.ReadingMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.icon).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 108)
                .help("翻译 = 网页内原位翻译；总结 = 提炼要点并在本窗口显示")

                Button {
                    state.run(.smart)
                } label: {
                    Label(state.readingMode == .summarize ? "总结当前页面" : "翻译当前页面",
                          systemImage: state.readingMode == .summarize ? "text.alignleft" : "text.bubble")
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("t", modifiers: [.command, .option])
                .help("网页 → 直接在网页内翻译；非网页 → 在本窗口显示（\(settings.hotkeyPanel.displayString)）")

                Menu {
                    Button {
                        state.run(.officeCopy)
                    } label: {
                        Label("导出整份译本　另存为独立文件并打开", systemImage: "doc.badge.arrow.up")
                    }
                    Button {
                        state.run(.panel)
                    } label: {
                        Label("在 App 窗口中翻译　不注入网页", systemImage: "macwindow")
                    }
                    Button {
                        state.run(.inject)
                    } label: {
                        Label("网页就地对照　把译文插进网页里，边读边看（仅浏览器）", systemImage: "rectangle.split.2x1")
                    }
                    Button {
                        state.run(.panelOCR)
                    } label: {
                        Label("OCR 翻译窗口　截图识别，用于抓不到文字的画面", systemImage: "text.viewfinder")
                    }
                    Button {
                        state.run(.summarize)
                    } label: {
                        Label("总结当前页面　提炼要点，在本窗口显示（需 LLM 后端）", systemImage: "text.alignleft")
                    }
                    if state.injectedOnURL != nil {
                        Divider()
                        Button {
                            state.run(.restore)
                        } label: {
                            Label("还原网页原文", systemImage: "arrow.uturn.backward")
                        }
                    }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("特殊场景：就地对照（⌥⌘B）/ OCR（⇧⌥⌘O）/ 还原")

                Spacer(minLength: 0)

                Menu {
                    Button("复制译文") { state.copyTranslation() }
                    Button("复制原文") { state.copySource() }
                    Button("复制对照") { state.copyBilingual() }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 36)
                .help("复制")
            }

            HStack(spacing: 8) {
                Picker("", selection: $state.viewMode) {
                    ForEach(AppState.ViewMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)

                Picker("", selection: $settings.capturePreference) {
                    ForEach(CapturePreference.allCases) { preference in
                        Text(preference.shortName).tag(preference)
                    }
                }
                .labelsHidden()
                .frame(width: 108)
                .help("识别（抓取）模式：自动 / 浏览器脚本 / 辅助功能 / OCR")

                Picker("", selection: targetBinding) {
                    ForEach(TargetLanguage.catalog) { language in Text(language.name).tag(language.code) }
                }
                .labelsHidden()
                .frame(width: 120)
                .help("目标语言")

                TextField("筛选", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 160)

                Spacer(minLength: 0)
            }
        }
    }

    /// Tells the user they have moved to a different page/window since the last capture,
    /// so they know the result on screen is stale and a re-capture is one keystroke away.
    private var switchedHint: String? {
        guard let page = state.page, !monitor.appName.isEmpty else { return nil }
        if monitor.appName != page.appName {
            return "⚠️ 已切换到 \(monitor.appName)（上次抓的是 \(page.appName)）— 按 \(settings.hotkeyPanel.displayString) 重新抓取"
        }
        let live = monitor.windowTitle
        let done = page.title
        if !live.isEmpty, !done.isEmpty, live != done,
           !live.contains(done), !done.contains(live) {
            let t = live.count > 40 ? String(live.prefix(39)) + "…" : live
            return "⚠️ 当前页面已是「\(t)」— 按 \(settings.hotkeyPanel.displayString) 重新抓取"
        }
        return nil
    }

    private var targetBinding: Binding<String> {
        Binding(
            get: { settings.targetLanguageCode },
            set: { newValue in
                guard newValue != settings.targetLanguageCode else { return }
                settings.targetLanguageCode = newValue
                if state.page != nil { state.run(.retranslate) }
            }
        )
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch state.phase {
        case .idle:
            emptyState(icon: "character.book.closed",
                       title: "还没有翻译过内容",
                       detail: "点击上方「翻译当前页面」，或按 ⌥⌘T。\n网页内双语对照按 ⌥⌘B；画面抓不到文字按 ⇧⌥⌘O。")
        case .capturing:
            busyState(text: "正在抓取 \(CaptureRouter.frontApp()?.name ?? "页面") 的内容…")
        case .translating:
            busyState(text: "正在用 \(settings.providerID.shortName) 翻译 \(state.page?.blocks.count ?? 0) 段到\(settings.targetLanguage.name)…")
        case .failed:
            errorState
        case .ready:
            if state.summary != nil {
                summaryView
            } else {
                list
            }
        }
    }

    private var summaryView: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "text.alignleft").foregroundStyle(Color.accentColor)
                        Text("页面总结").font(.headline)
                        Spacer()
                        CopyActionButton(title: "复制", style: .bordered, font: .callout) {
                            state.summary ?? ""
                        }
                        Button("重新总结") { state.run(.summarize) }
                            .buttonStyle(.bordered)
                    }
                    Text(state.summary ?? "")
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let card = state.summaryConversation,
                       card.conversationReady || !card.conversation.isEmpty {
                        ExplanationConversationHistory(model: card)
                    }
                }
                .padding(16)
            }
            if let card = state.summaryConversation, card.conversationReady {
                Divider()
                ExplanationConversationComposer(model: card)
            }
        }
    }

    private var list: some View {
        let pairs = filteredPairs
        return Group {
            if pairs.isEmpty {
                emptyState(icon: "text.magnifyingglass", title: "没有匹配的内容", detail: "换个筛选词，或重新抓取页面。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(pairs, id: \.index) { pair in row(pair) }
                    }
                    .padding(14)
                }
            }
        }
    }

    private struct Pair {
        let index: Int
        let source: String
        let translation: String
    }

    private var filteredPairs: [Pair] {
        let needle = filter.trimmingCharacters(in: .whitespaces)
        guard let page = state.page else { return [] }
        var pairs: [Pair] = []
        for (i, block) in page.blocks.enumerated() {
            let translation = i < state.translations.count ? state.translations[i] : ""
            if !needle.isEmpty,
               !block.text.localizedCaseInsensitiveContains(needle),
               !translation.localizedCaseInsensitiveContains(needle) { continue }
            pairs.append(Pair(index: i, source: block.text, translation: translation))
        }
        return pairs
    }

    @ViewBuilder
    private func row(_ pair: Pair) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch state.viewMode {
            case .sourceOnly:
                Text(pair.source).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            case .translationOnly:
                Text(pair.translation.isEmpty ? "—" : pair.translation)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            case .bilingual:
                if pair.source.count <= 40, pair.translation.count <= 60 {
                    // 短句一行读完：原文 → 译文
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(pair.source)
                            .font(.callout).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                        Image(systemName: "arrow.right")
                            .font(.caption2).foregroundStyle(.tertiary)
                        Text(pair.translation.isEmpty ? "…" : pair.translation)
                            .textSelection(.enabled)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(pair.source)
                        .font(.callout).foregroundStyle(.secondary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    Text(pair.translation.isEmpty ? "…" : pair.translation)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(pair.index.isMultiple(of: 2) ? Color.primary.opacity(0.035) : Color.clear))
        .contextMenu {
            Button("复制原文") { Self.copy(pair.source) }
            Button("复制译文") { Self.copy(pair.translation) }
        }
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: - Placeholder states

    private func emptyState(icon: String, title: String, detail: String) -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    Image(systemName: icon).font(.system(size: 40)).foregroundStyle(.tertiary)
                    Text(title).font(.headline)
                    Text(detail)
                        .font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }

    private func busyState(text: String) -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    Group {
                        if state.progressFraction > 0 { ProgressView(value: state.progressFraction) }
                        else { ProgressView() }
                    }
                    .controlSize(.large)
                    .frame(maxWidth: 280)

                    Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)

                    HStack(spacing: 8) {
                        if !state.progressLabel.isEmpty {
                            Text(state.progressLabel).font(.caption).foregroundStyle(.secondary)
                        }
                        elapsedLabel
                    }
                    Button("取消") { state.cancel() }.buttonStyle(.bordered)
                }
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }

    private var elapsedLabel: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Group {
                if let start = state.runStartedAt {
                    Text("已等待 \(Int(context.date.timeIntervalSince(start)))s")
                        .font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                }
            }
        }
    }

    private var errorState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("出错了", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).foregroundStyle(.orange)
                Text(state.errorMessage ?? "未知错误")
                    .font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("重试") { state.run(.panel) }.buttonStyle(.borderedProminent)
                    Button("用 OCR 重试") { state.run(.panelOCR) }.buttonStyle(.bordered)
                    Button("打开设置") { state.mainPane = .settings }.buttonStyle(.bordered)
                    if (state.errorMessage ?? "").contains("辅助功能") || (state.errorMessage ?? "").contains("屏幕录制") {
                        Button("重启 App 使权限生效") { AppRelauncher.relaunch() }.buttonStyle(.bordered)
                    }
                    if (state.errorMessage ?? "").contains("JavaScript") {
                        Button("重启 Chrome 并重试") {
                            Task {
                                BrowserSwitchEnabler.enable(bundleID: "com.google.Chrome")
                                await BrowserSwitchEnabler.relaunch(bundleID: "com.google.Chrome")
                                state.run(.panel)
                            }
                        }
                        .buttonStyle(.bordered)
                        .help("写入开关 → 重启 Chrome（标签页自动恢复）→ 重新翻译")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
    }

    private var notesFooter: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(state.notes.enumerated()), id: \.offset) { _, note in
                Text(note).font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }
}
