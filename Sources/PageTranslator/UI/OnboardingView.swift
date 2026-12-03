import AppKit
import SwiftUI

/// Four-step interactive onboarding sheet shown automatically on first launch and
/// available anytime via the Home hero bar, app menu bar, or Settings/main menu.
struct OnboardingView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings

    @State private var step = 0
    @State private var accessibilityGranted = Permissions.accessibilityGranted
    @State private var screenRecordingGranted = Permissions.screenRecordingGranted
    @State private var resettingPermissions = false
    @State private var resetStatus: String?
    @State private var draftBaseURL = ""
    @State private var draftModel = ""
    @State private var draftAPIKey = ""
    @State private var showAPIKey = false
    @State private var syncTask: Task<Void, Never>?

    private let stepTitles = ["认识 LingoOS", "权限准备", "引擎与语言", "快捷操作"]

    private var versionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0.5"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            stepContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: 680, height: 540)
        .background(LingoTheme.canvas)
        .tint(LingoTheme.accent)
        .onAppear {
            loadEngineDrafts()
        }
        .onDisappear {
            flushEngineDrafts()
        }
        .onChange(of: draftBaseURL) { _, _ in scheduleEngineDraftSync() }
        .onChange(of: draftModel) { _, _ in scheduleEngineDraftSync() }
        .onChange(of: draftAPIKey) { _, _ in scheduleEngineDraftSync() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                LingoMark(size: 28)
                Text("LingoOS 使用指引")
                    .font(.headline)
                Text("v\(versionString)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Spacer()
                Button("跳过指引") {
                    completeOnboarding()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                ForEach(Array(stepTitles.enumerated()), id: \.offset) { index, title in
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { step = index }
                    } label: {
                        HStack(spacing: 6) {
                            Text("\(index + 1)")
                                .font(.caption2.weight(.bold))
                                .frame(width: 18, height: 18)
                                .background(index == step ? LingoTheme.accent : (index < step ? Color.green : Color.primary.opacity(0.12)), in: Circle())
                                .foregroundStyle(index <= step ? Color.white : Color.secondary)
                            Text(title)
                                .font(.caption.weight(index == step ? .semibold : .regular))
                                .foregroundStyle(index == step ? .primary : .secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .background(
                            index == step ? LingoTheme.accent.opacity(0.10) : Color.primary.opacity(0.03),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var stepContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch step {
                case 0: welcomeStep
                case 1: permissionsStep
                case 2: engineStep
                default: shortcutsStep
                }
            }
            .padding(22)
        }
    }

    // MARK: - Step 1: Overview & Floating Style

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                LingoMark(size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("让整个 Mac，都说你的语言")
                        .font(.title3.weight(.semibold))
                    Text("无需扩展、无第三方运行时依赖，随时覆盖网页、文档、划词、截图与字幕。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .lingoCard(padding: 14)

            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10)
            ], spacing: 10) {
                featureCard(icon: "cursorarrow.click.2", title: "划词与词典", detail: "选中文字即现工具条；单词自动呈现音标、词组与例句，可安全写回输入框。")
                featureCard(icon: "globe", title: "原位网页翻译", detail: "支持 Chrome / Safari / Edge / Arc，提供双语对照、悬停看译与模糊学习模式。")
                featureCard(icon: "viewfinder", title: "截图 OCR & 文档", detail: "框选屏幕智能合并断行或纯提字；WPS/Office 支持可见页阅读与译本导出。")
                featureCard(icon: "tray.and.arrow.down", title: "文件拖入直译", detail: "直接把 DOCX、XLSX、PPTX、PDF、TXT 或图片拖到桌面胶囊即可翻译。")
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("选择你的桌面悬浮入口样式")
                        .font(.subheadline.weight(.semibold))
                    Text("默认吸附屏幕边缘不挡视野，随时可在设置或右键切换。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("悬浮样式", selection: $settings.capsuleStyle) {
                    ForEach(CapsuleStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 220)
            }
            .lingoCard(padding: 14)
        }
    }

    // MARK: - Step 2: Permissions

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("按需开启系统权限")
                        .font(.title3.weight(.semibold))
                    Text("只有用到对应功能时才需要授权，随时可跳过并在「设置 → 权限与关于」补齐。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    refreshPermissions()
                } label: {
                    Label("重新检测", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            permissionRow(
                icon: "hand.point.up.left.fill",
                title: "辅助功能（推荐优先开启）",
                detail: "用于划词工具条、连按 3 次空格原地译，以及在编辑框写回译文。",
                granted: accessibilityGranted,
                buttonTitle: accessibilityGranted ? "已授权" : "前往授权"
            ) {
                Permissions.requestAccessibility()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { refreshPermissions() }
            }

            permissionRow(
                icon: "rectangle.dashed.badge.record",
                title: "屏幕录制（OCR 与 Office 必选）",
                detail: "用于截图翻译、图片提字、WPS/Office 可见页识别与系统音频字幕。",
                granted: screenRecordingGranted,
                buttonTitle: screenRecordingGranted ? "已授权" : "前往授权"
            ) {
                Permissions.requestScreenRecording()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { refreshPermissions() }
            }

            HStack(spacing: 12) {
                Image(systemName: "applescript")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动化 & 浏览器开关（网页翻译用）")
                        .font(.subheadline.weight(.semibold))
                    Text("首次翻译网页时请点「好」，并在 Chrome/Edge「视图 → 开发者」或 Safari「开发」中开启「允许 Apple 事件中的 JavaScript」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("打开自动化设置") {
                    Permissions.openSettings(pane: .automation)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .lingoCard(padding: 13)

            if Permissions.isOutsideApplications {
                VStack(alignment: .leading, spacing: 6) {
                    Text("当前运行位置不在「应用程序」中（\(Bundle.main.bundlePath)），macOS 不会持久匹配系统设置中的权限。建议先将 LingoOS.app 移到「应用程序」后再打开。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("打开应用程序文件夹") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .lingoCard(padding: 12)
            }

            if !accessibilityGranted || !screenRecordingGranted {
                VStack(alignment: .leading, spacing: 6) {
                    Text("如果是覆盖更新了新版、系统设置里开关开着却仍显示未授权，需先清理旧版权限记录再重新勾选。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button(resettingPermissions ? "正在重置…" : "升级后权限失效？一键重置旧版记录") {
                            resetOldPermissions()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(resettingPermissions)

                        Button("重启 App 生效") {
                            AppRelauncher.relaunch()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    if let resetStatus {
                        Text(resetStatus)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .lingoCard(padding: 12)
            }
        }
    }

    // MARK: - Step 3: Translation Engine & Language

    private var engineStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("配置目标语言与 LLM 翻译模型")
                    .font(.title3.weight(.semibold))
                Text("所有翻译统一通过 OpenAI 兼容大模型或本地 Ollama 完成，不使用本地系统兜底。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 12) {
                HStack {
                    Text("默认目标语言")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Picker("默认目标语言", selection: $settings.targetLanguageCode) {
                        ForEach(TargetLanguage.catalog) { lang in
                            Text(lang.name).tag(lang.code)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }

                Divider()

                HStack {
                    Text("Base URL")
                        .font(.subheadline.weight(.medium))
                        .frame(width: 90, alignment: .leading)
                    TextField("", text: $draftBaseURL, prompt: Text("https://api.openai.com/v1"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { flushEngineDrafts() }
                }

                HStack {
                    Text("模型名称")
                        .font(.subheadline.weight(.medium))
                        .frame(width: 90, alignment: .leading)
                    TextField("", text: $draftModel, prompt: Text("gpt-4o-mini"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { flushEngineDrafts() }
                }

                HStack {
                    Text("API Key")
                        .font(.subheadline.weight(.medium))
                        .frame(width: 90, alignment: .leading)
                    Group {
                        if showAPIKey {
                            TextField("", text: $draftAPIKey, prompt: Text("sk-…（Ollama 等本机接口可留空）"))
                        } else {
                            SecureField("", text: $draftAPIKey, prompt: Text("sk-…（Ollama 等本机接口可留空）"))
                        }
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { flushEngineDrafts() }

                    Button {
                        showAPIKey.toggle()
                    } label: {
                        Image(systemName: showAPIKey ? "eye.slash" : "eye")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(showAPIKey ? "隐藏 API Key" : "显示 API Key")
                }
            }
            .lingoCard(padding: 14)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("检测模型文本 / 视觉能力与术语表？")
                        .font(.subheadline.weight(.semibold))
                    Text("可随时前往「设置 → 翻译后端」执行能力检测、切换译文风格或配置术语表。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("打开完整引擎配置…") {
                    completeOnboarding()
                    state.mainPane = .settings
                    state.settingsTab = .backend
                }
                .buttonStyle(.bordered)
            }
            .lingoCard(padding: 14)
        }
    }

    // MARK: - Step 4: Power Triggers & Gestures

    private var shortcutsStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("常用高频操作速查")
                    .font(.title3.weight(.semibold))
                Text("记住下面几个手势和快捷键，无需切换窗口就能在任何应用里顺手翻译。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10)
            ], spacing: 10) {
                shortcutTile(key: "连按 3 次空格", title: "输入框原地替换", detail: "在微信、邮件或网页输入框写完连敲 3 下空格即替换为译文，⌘Z 可撤销。")
                shortcutTile(key: settings.hotkeyClipboard.displayString, title: "剪贴板历史浮窗", detail: "随时调出最近复制的文字、链接与图片，支持分类搜索、翻译与一键粘贴（可在设置修改快捷键）。")
                shortcutTile(key: "\(settings.hotkeyRegion.displayString) / \(settings.hotkeyRegionExtract.displayString)", title: "截图工作台 / 纯提字", detail: "支持定屏框选、标注、马赛克、贴图、翻译与二维码识别（可在设置修改快捷键）。")
                shortcutTile(key: settings.hotkeyInput.displayString, title: "多语气写作翻译", detail: "把当前输入框草稿按商务、自然或礼貌语气翻译，并显示回译校验。")
                shortcutTile(key: settings.hotkeyInject.displayString, title: "浏览器原位翻译", detail: "免扩展直接在原网页切换译文、双语对照与模糊学习模式。")
                shortcutTile(key: "拖拽文件到胶囊", title: "一键文件 / 图片翻译", detail: "把 PDF、DOCX、XLSX、PPTX、TXT 或图片拖进桌面胶囊即可开始。")
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            if step > 0 {
                Button("上一步") {
                    withAnimation(.easeInOut(duration: 0.16)) { step -= 1 }
                }
                .buttonStyle(.bordered)
            }
            Spacer()
            if step < stepTitles.count - 1 {
                Button("下一步") {
                    withAnimation(.easeInOut(duration: 0.16)) { step += 1 }
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("收起到悬浮胶囊体验") {
                    settings.showCapsule = true
                    completeOnboarding()
                    MainWindowController.shared.hide()
                }
                .buttonStyle(.bordered)
                Button("开始使用 LingoOS") {
                    completeOnboarding()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
    }

    // MARK: - Subviews & Helpers

    private func featureCard(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lingoCard(padding: 12)
    }

    private func permissionRow(icon: String, title: String, detail: String,
                               granted: Bool, buttonTitle: String,
                               action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(granted ? Color.green : Color.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(granted ? "已就绪" : "待授权")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(granted ? Color.green : Color.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background((granted ? Color.green : Color.orange).opacity(0.12), in: Capsule())
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(buttonTitle, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(granted)
        }
        .lingoCard(padding: 13)
    }

    private func shortcutTile(key: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(key)
                    .font(.caption.weight(.semibold).monospaced())
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lingoCard(padding: 11)
    }

    private func refreshPermissions() {
        accessibilityGranted = Permissions.accessibilityGranted
        screenRecordingGranted = Permissions.screenRecordingGranted
    }

    private func resetOldPermissions() {
        resettingPermissions = true
        resetStatus = "正在清理旧版 TCC 权限记录…"
        Task.detached {
            let message = Permissions.resetStaleTCCPermissions()
            await MainActor.run {
                resetStatus = message
                resettingPermissions = false
                refreshPermissions()
            }
        }
    }

    private func loadEngineDrafts() {
        draftBaseURL = settings.openAIBaseURL
        draftModel = settings.openAIModel
        draftAPIKey = settings.openAIKey
    }

    private func scheduleEngineDraftSync() {
        syncTask?.cancel()
        syncTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            flushEngineDrafts()
        }
    }

    private func flushEngineDrafts() {
        syncTask?.cancel()
        syncTask = nil
        if settings.openAIBaseURL != draftBaseURL { settings.openAIBaseURL = draftBaseURL }
        if settings.openAIModel != draftModel { settings.openAIModel = draftModel }
        if settings.openAIKey != draftAPIKey { settings.openAIKey = draftAPIKey }
    }

    private func completeOnboarding() {
        flushEngineDrafts()
        settings.hasCompletedOnboarding = true
        state.showOnboarding = false
    }
}
