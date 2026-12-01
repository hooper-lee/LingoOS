import SwiftUI
import AppKit
import ServiceManagement

/// All preferences, embedded as the 「设置」 detail pane of the main window.
struct SettingsPane: View {

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            Picker("设置分类", selection: $state.settingsTab) {
                ForEach(AppState.SettingsTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 480)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)

            Divider()

            Group {
                switch state.settingsTab {
                case .general: GeneralTab()
                case .backend: BackendTab()
                case .capture: CaptureTab()
                case .hotkeys: HotkeyTab()
                case .permissions: PermissionsTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environmentObject(settings)
        .environmentObject(state)
    }
}

// MARK: - 通用

private struct GeneralTab: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section("语言") {
                Picker("目标语言", selection: $settings.targetLanguageCode) {
                    ForEach(TargetLanguage.catalog) { language in
                        Text("\(language.name)  \(language.localName)").tag(language.code)
                    }
                }
                Picker("总结语言", selection: $settings.summaryLanguageCode) {
                    ForEach(TargetLanguage.catalog) { language in
                        Text(language.name).tag(language.code)
                    }
                }
                Picker("源语言", selection: $settings.sourceLanguageCode) {
                    Text("自动检测").tag("auto")
                    ForEach(TargetLanguage.catalog) { language in
                        Text(language.name).tag(language.code)
                    }
                }
                .onChange(of: settings.sourceLanguageCode) { _, _ in }
            }

            Section("写作与隐私") {
                Picker("写作目标语言", selection: $settings.writingLanguageCode) {
                    ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                }
                Toggle("仅本地模式（只使用 Apple 翻译）", isOn: $settings.localOnly)
                Text("开启后禁止云端翻译与 AI 增强；语言包不可用时直接提示。关闭后按所选引擎处理，失败仅按设置回退 Apple。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("清除翻译缓存") { Task { await TranslationCache.shared.clear() } }
            }
            Section("窗口与桌面宠物") {
                Toggle("选中文字后显示轻量工具条", isOn: $settings.showSelectionToolbar)
                Text("划选或键盘扩选后显示；点击翻译、解释或总结才开始处理。需要辅助功能权限，关闭后仍可用划词快捷键唤出。")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("显示桌面悬浮入口", isOn: $settings.showCapsule)
                Picker("悬浮样式", selection: $settings.capsuleStyle) {
                    ForEach(CapsuleStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)
                .disabled(!settings.showCapsule)
                Picker("吸附位置", selection: $settings.capsuleDockEdge) {
                    ForEach(CapsuleDockEdge.allCases) { edge in
                        Text(edge.displayName).tag(edge)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)
                .disabled(!settings.showCapsule || settings.capsuleStyle != .pill)
                Toggle("允许宠物空闲时自动漫游", isOn: $settings.petRoaming)
                    .disabled(!settings.showCapsule || settings.capsuleStyle != .alien)
                Toggle("允许宠物空闲时自言自语", isOn: $settings.petChatter)
                    .disabled(!settings.showCapsule || settings.capsuleStyle != .alien)
                Toggle("语音朗读宠物回应", isOn: $settings.petVoiceEnabled)
                    .disabled(!settings.showCapsule || settings.capsuleStyle != .alien)
                Picker("宠物人格", selection: $settings.petPersona) {
                    ForEach(PetPersona.allCases) { persona in
                        Text(persona.displayName).tag(persona)
                    }
                }
                .disabled(!settings.showCapsule || settings.capsuleStyle != .alien || !settings.petChatter)
                Stepper(value: $settings.petChatterDelayMinutes, in: 1...60, step: 1) {
                    Text("空闲 \(Int(settings.petChatterDelayMinutes)) 分钟后开始说话")
                }
                .disabled(!settings.showCapsule || settings.capsuleStyle != .alien || !settings.petChatter)
                Text("可切换「外星人宠物」或吸附在屏幕左/右边缘的「极简胶囊」（支持拖动贴边或右键直接切换）。")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("翻译完成后自动打开主窗口", isOn: $settings.showPanelAutomatically)
                HStack {
                    Text("浮窗不透明度")
                    Slider(value: $settings.panelOpacity, in: 0.5...1.0)
                    Text("\(Int(settings.panelOpacity * 100))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 46, alignment: .trailing)
                }

            }

            Section("快捷触发与阅读体验") {
                Toggle("输入框连按 3 次空格原地翻译", isOn: $settings.tripleSpaceTranslateEnabled)
                Text("在任意外部输入框写完内容后连敲 3 下空格，自动去掉末尾空格并原地替换为目标语言（原应用 ⌘Z 可撤销）。")
                    .font(.caption).foregroundStyle(.secondary)

                Toggle("双击 ⌘C 快速翻译剪贴板", isOn: $settings.doubleCmdCTranslateEnabled)
                Text("在其他应用中连续按两次 ⌘C，立即弹出翻译卡片，无需常驻划词条也可快速查译。")
                    .font(.caption).foregroundStyle(.secondary)

                Toggle("输入翻译显示回译校验", isOn: $settings.inputBackTranslationEnabled)
                Text("使用 ⌥↩ 生成外文回复后，自动将译文回译对比，确认语气和含义无误再插入。")
                    .font(.caption).foregroundStyle(.secondary)

                Toggle("划选单词自动切换词典模式", isOn: $settings.autoDictionaryMode)
                Text("划选 1-2 个单词或短语时，额外展示音标（支持美/英发音）、词性释义、搭配与双语例句。")
                    .font(.caption).foregroundStyle(.secondary)

                Toggle("截图 OCR 智能合并段落断行", isOn: $settings.ocrSmartUnwrap)
                Text("自动合并论文/网页截图中的硬换行与英文连字符断词，识别双栏排版顺序。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("划词自定义 Prompt 动作") {
                CustomSelectionActionsEditor()
            }

            Section("网页就地对照样式") {
                Picker("注入方式", selection: $settings.injectStyle) {
                    ForEach(InjectStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.radioGroup)
                Text("译文模式只更新文本节点；还原时保留网页事件和表单状态。双语模式的文字增长可能改变换行。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("启动") {
                LaunchAtLoginToggle()
            }
        }
        .formStyle(.grouped)
    }
}

private struct LaunchAtLoginToggle: View {
    @State private var enabled = SMAppService.mainApp.status == .enabled
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("登录时自动启动", isOn: $enabled)
                .onChange(of: enabled) { _, newValue in
                    do {
                        if newValue { try SMAppService.mainApp.register() }
                        else { try SMAppService.mainApp.unregister() }
                        message = nil
                    } catch {
                        enabled = SMAppService.mainApp.status == .enabled
                        message = "设置失败：\(error.localizedDescription)"
                    }
                }
            if let message {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

// MARK: - 翻译后端

struct BackendTab: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var deepLStatus: String?
    @State private var llmStatus: String?
    @State private var llmFailed = false
    @State private var testing = false
    @State private var voiceStatus: String?
    @State private var voiceFailed = false
    @State private var testingVoice = false

    var body: some View {
        Form {
            Section("后端") {
                Picker("首选后端", selection: $settings.providerID) {
                    ForEach(ProviderID.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                Toggle("失败时自动回退到 Apple 离线翻译", isOn: $settings.fallbackToApple)
            }

            Section("多引擎并行对比") {
                Toggle("划词翻译时自动展开多引擎对比", isOn: $settings.multiEngineCompareEnabled)
                HStack(spacing: 16) {
                    ForEach(ProviderID.allCases) { provider in
                        Toggle(provider.shortName, isOn: Binding(
                            get: { settings.compareProviderIDs.contains(provider) },
                            set: { included in
                                var list = settings.compareProviderIDs
                                if included {
                                    if !list.contains(provider) { list.append(provider) }
                                } else {
                                    list.removeAll { $0 == provider }
                                }
                                settings.compareProviderIDs = list
                            }
                        ))
                        .toggleStyle(.checkbox)
                    }
                }
                Text("可在划词卡片底部随时点击「多引擎对比」查看各引擎并发译文，未开启自动展开时按需对比。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Apple 翻译（离线 / 免费）") {
                Text("需要 macOS 15+，并在「系统设置 → 通用 → 语言与地区 → 翻译语言」中下载对应语言包。无需任何 API Key。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("DeepL") {
                SecureField("API Key", text: $settings.deepLKey, prompt: Text("xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx:fx"))
                Toggle("使用免费版端点 (api-free.deepl.com)", isOn: $settings.deepLUsesFreeTier)
                HStack {
                    Button(testing ? "测试中…" : "测试连接") { testDeepL() }
                        .disabled(settings.deepLKey.isEmpty || testing)
                    if let deepLStatus {
                        Text(deepLStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section("LLM（OpenAI 兼容：OpenAI / DeepSeek / Qwen / Kimi / Ollama…）") {
                TextField("Base URL", text: $settings.openAIBaseURL, prompt: Text("https://api.openai.com/v1"))
                TextField("模型", text: $settings.openAIModel, prompt: Text("gpt-4o-mini"))
                SecureField("API Key", text: $settings.openAIKey, prompt: Text("sk-…"))
                Picker("翻译风格", selection: $settings.llmStyle) {
                    ForEach(LLMStyle.allCases) { style in Text(style.displayName).tag(style) }
                }
                Toggle("关闭模型推理以加速（thinking: disabled）", isOn: $settings.llmDisableThinking)
                Text("实测可提速约 3 倍。若所用端点不接受该参数，会自动去掉后重试，无需手动关。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button(testing ? "正在检测文本、视觉与接口能力…" : "测试连接与模型能力") { testLLM() }
                        .disabled(!llmTestAllowed || testing)
                    if let llmStatus {
                        Text(llmStatus).font(.caption).foregroundStyle(llmFailed ? Color.orange : Color.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("模型能力（实测）").font(.system(size: 11, weight: .medium))
                        Spacer()
                        if let report = settings.currentLLMCapabilityReport {
                            Text(report.testedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2).foregroundStyle(.tertiary)
                        } else {
                            Text("待检测").font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    let report = settings.currentLLMCapabilityReport
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 7) { capabilityBadges(report) }
                        VStack(alignment: .leading, spacing: 7) { capabilityBadges(report) }
                    }
                    Text(report == nil ? "点击上方按钮后，将使用小请求逐项验证；修改 Base URL 或模型后需重新检测。" : "能力来自当前接口的实际请求。将鼠标停在未通过项目上可查看原因。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(10)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
            }

            Section("外星人实时语音对话（Qwen Audio Realtime）") {
                TextField("Base URL / WebSocket 地址", text: $settings.qwenRealtimeURL,
                          prompt: Text("https://…/compatible-mode/v1"))
                TextField("模型", text: $settings.qwenRealtimeModel,
                          prompt: Text("qwen-audio-3.0-realtime-plus"))
                SecureField("API Key", text: $settings.qwenRealtimeAPIKey, prompt: Text("sk-…"))
                Picker("模型声音", selection: $settings.qwenRealtimeVoice) {
                    Text("longanqian（默认）").tag("longanqian")
                    Text("longanlingxin").tag("longanlingxin")
                    Text("longanlingxi").tag("longanlingxi")
                    Text("longanxiaoxin").tag("longanxiaoxin")
                    Text("longanlufeng").tag("longanlufeng")
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("附加人格指令（可选）").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $settings.qwenRealtimeInstructions)
                        .font(.callout)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 54)
                        .background(LingoTheme.textSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(LingoTheme.hairline.opacity(0.65)))
                }
                HStack {
                    Button(testingVoice ? "连接中…" : "测试实时语音连接") { testRealtimeVoice() }
                        .disabled(!voiceTestAllowed || testingVoice)
                    if let voiceStatus {
                        Text(voiceStatus).font(.caption).foregroundStyle(voiceFailed ? Color.orange : Color.secondary)
                    }
                }
                HStack(spacing: 7) {
                    capabilityPill("音频输入", icon: "mic.fill")
                    capabilityPill("语音输出", icon: "speaker.wave.2.fill")
                    capabilityPill("实时转写", icon: "captions.bubble.fill")
                    capabilityPill("自动断句", icon: "waveform.badge.mic")
                    capabilityPill("插话打断", icon: "arrow.uturn.backward.circle.fill")
                }
                Text("可直接粘贴模型平台显示的 https://…/compatible-mode/v1，应用会自动转换成同一工作空间的实时 WebSocket 地址。宠物气泡中的麦克风按钮会启动连续对话；使用扬声器时建议佩戴耳机，避免回声被麦克风再次收录。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("术语表（仅 LLM 生效）") {
                Text("每行一条，格式「原文 = 译法」。以 # 开头的行会被忽略。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $settings.glossary)
                    .font(.system(.callout, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(minHeight: 90)
                    .background(LingoTheme.textSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(LingoTheme.hairline.opacity(0.65)))
            }
        }
        .formStyle(.grouped)
    }

    private func testDeepL() {
        testing = true
        deepLStatus = nil
        let key = settings.deepLKey
        let free = settings.deepLUsesFreeTier
        Task {
            do { deepLStatus = try await DeepLProvider.verify(key: key, freeTier: free) }
            catch { deepLStatus = error.localizedDescription }
            testing = false
        }
    }

    private func testLLM() {
        testing = true
        llmStatus = nil
        llmFailed = false
        let base = settings.openAIBaseURL
        let key = settings.openAIKey
        let model = settings.openAIModel
        Task {
            do {
                let report = try await OpenAICompatibleProvider.probeCapabilities(baseURL: base, key: key, model: model)
                settings.llmCapabilityReport = report
                let supported = [report.text, report.vision, report.structuredOutput, report.thinkingDisabled]
                    .filter { $0 == .supported }.count
                llmStatus = "连接正常 · 已确认 \(supported)/4 项能力"
            } catch {
                llmFailed = true
                llmStatus = error.localizedDescription
            }
            testing = false
        }
    }

    private func testRealtimeVoice() {
        testingVoice = true; voiceStatus = nil; voiceFailed = false
        let endpoint = settings.qwenRealtimeURL
        let key = settings.qwenRealtimeAPIKey
        let model = settings.qwenRealtimeModel
        Task {
            do { voiceStatus = try await RealtimeVoiceController.probe(endpoint: endpoint, key: key, model: model) }
            catch { voiceFailed = true; voiceStatus = error.localizedDescription }
            testingVoice = false
        }
    }

    private var voiceTestAllowed: Bool {
        !settings.qwenRealtimeAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !settings.qwenRealtimeURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !settings.qwenRealtimeModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func capabilityPill(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(Color.green)
            .background(Color.green.opacity(0.10), in: Capsule())
    }

    private var llmTestAllowed: Bool {
        guard !settings.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let host = URL(string: settings.openAIBaseURL)?.host else { return false }
        return !settings.openAIKey.isEmpty || ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    @ViewBuilder private func capabilityBadges(_ report: LLMCapabilityReport?) -> some View {
        capabilityBadge("文本生成", icon: "text.bubble", state: report?.text ?? .unknown, detail: nil)
        capabilityBadge("视觉理解", icon: "photo", state: report?.vision ?? .unknown, detail: report?.details["vision"])
        capabilityBadge("结构化输出", icon: "curlybraces", state: report?.structuredOutput ?? .unknown, detail: report?.details["structuredOutput"])
        capabilityBadge("关闭推理", icon: "bolt", state: report?.thinkingDisabled ?? .unknown, detail: report?.details["thinkingDisabled"])
    }

    private func capabilityBadge(_ title: String, icon: String, state: LLMCapabilityState, detail: String?) -> some View {
        let color: Color = state == .supported ? .green : state == .unsupported ? .orange : .secondary
        let symbol = state == .supported ? "checkmark.circle.fill" : state == .unsupported ? "xmark.circle.fill" : "minus.circle"
        return HStack(spacing: 5) {
            Image(systemName: icon)
            Text(title)
            Image(systemName: symbol).foregroundStyle(color)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(color.opacity(0.10), in: Capsule())
        .help(detail ?? (state == .supported ? "实测支持" : state == .unknown ? "尚未检测" : "实测未通过"))
    }
}

// MARK: - 抓取

private struct CaptureTab: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section("抓取策略") {
                Picker("首选方式", selection: $settings.capturePreference) {
                    ForEach(CapturePreference.allCases) { preference in
                        Text(preference.displayName).tag(preference)
                    }
                }
                Text("""
                浏览器脚本：最干净，可拿到完整正文并支持就地对照（需在浏览器里开启「允许 Apple 事件中的 JavaScript」）
                辅助功能：通用于任意 App，只拿得到已渲染的内容
                OCR：兜底，截图 + 本地识别，任何窗口都能用
                失败时会自动按 脚本 → 辅助功能 → OCR 的顺序降级。
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("网站自动翻译规则") {
                SiteRulesEditor()
            }

            Section("数量上限") {
                Stepper("最多抓取段落数：\(settings.maxBlocks)",
                        value: $settings.maxBlocks, in: 20...2000, step: 20)
                Stepper("最多抓取字符数：\(settings.maxChars)",
                        value: $settings.maxChars, in: 5_000...400_000, step: 5_000)
                Text("上限越高越慢、越费 API 额度。网页很长时建议先滚动到需要的位置再用辅助功能/OCR 抓取。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 快捷键

private struct HotkeyTab: View {
    @ObservedObject private var hotkeys = HotkeyCenter.shared
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section("固定入口") {
                LabeledContent("截图翻译", value: "⌥S")
                LabeledContent("截图仅提字（纯 OCR）", value: "⌥⇧S")
                LabeledContent("输入翻译", value: "⌥Enter")
                LabeledContent("输入框原地翻译", value: "连按 3 次空格")
                LabeledContent("快捷翻译剪贴板", value: "连按两次 ⌘C")
                LabeledContent("总结当前页面", value: "⌥⌘S")
                LabeledContent("打开完整工作台（应用内）", value: "⌘0")
                Text("单击菜单栏图标打开快捷操作；右键打开完整工作台。自定义快捷键请避开以上组合。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !hotkeys.registrationIssues.isEmpty {
                Section("需要调整") {
                    ForEach(hotkeys.registrationIssues, id: \.self) { Text($0).foregroundStyle(.orange) }
                }
            }
            Section("全局快捷键") {
                row("划词翻译 / 原地替换", spec: $settings.hotkeyPanel)
                row("网页就地双语对照", spec: $settings.hotkeyInject)
                row("OCR 翻译当前窗口", spec: $settings.hotkeyOCR)
                Button("恢复默认") {
                    settings.hotkeyPanel = .defaultPanel
                    settings.hotkeyInject = .defaultInject
                    settings.hotkeyOCR = .defaultOCR
                    AppDelegate.shared?.installHotkeys()
                }
            }
            Section {
                Text("点击输入框后按下新的组合键即可修改，必须包含 ⌘/⌥/⇧/⌃ 中至少一个修饰键。修改后立即生效。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.hotkeyPanel) { _, _ in AppDelegate.shared?.installHotkeys() }
        .onChange(of: settings.hotkeyInject) { _, _ in AppDelegate.shared?.installHotkeys() }
        .onChange(of: settings.hotkeyOCR) { _, _ in AppDelegate.shared?.installHotkeys() }
    }

    private func row(_ title: String, spec: Binding<HotkeySpec>) -> some View {
        HStack {
            Text(title)
            Spacer()
            HotkeyField(spec: spec, onCommit: { AppDelegate.shared?.installHotkeys() })
        }
    }
}

// MARK: - 权限与关于

private struct PermissionsTab: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var automationStatus = "未测试"
    /// Bumped every 2s so the granted/denied chips always reflect reality (TCC changes do not
    /// publish anything observable).
    @State private var permissionTick = 0
    @State private var report: [SelfTest.Line] = []
    @State private var testing = false
    @State private var downloadStatus: String?

    var body: some View {
        Form {
            Section("自检") {
                HStack {
                    Button(testing ? "运行中…" : "运行自检") { runSelfTest() }
                        .disabled(testing)
                    Button("下载当前语言对的离线包") { downloadLanguagePair() }
                        .disabled(testing)
                    Spacer()
                    Button("打开语言与地区设置") {
                        Permissions.openSettings(pane: .translationLanguages)
                    }
                }
                if let downloadStatus {
                    Text(downloadStatus).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if !report.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(report) { line in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: line.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(line.ok ? .green : .orange)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(line.name).font(.callout)
                                    Text(line.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                }
            }

            Section("系统权限") {
                Group {
                permissionRow(
                    name: "自动化 / Apple 事件",
                    detail: "用于向 Chrome、Safari 等发送脚本，抓取正文与就地注入译文。",
                    granted: nil
                ) {
                    Task {
                        automationStatus = await Permissions.requestAutomation() == nil ? "已授权" : "被拒绝"
                    }
                }

                permissionRow(
                    name: "辅助功能",
                    detail: "用于读取任意 App 窗口中的文字（通用抓取路径）。",
                    granted: Permissions.accessibilityGranted
                ) {
                    Permissions.requestAccessibility()
                    Permissions.openSettings(pane: .accessibility)
                }

                permissionRow(
                    name: "屏幕录制",
                    detail: "用于 OCR 兜底：截取当前窗口后本地识别文字。",
                    granted: Permissions.screenRecordingGranted
                ) {
                    Permissions.requestScreenRecording()
                    Permissions.openSettings(pane: .screenRecording)
                }

                if !Permissions.accessibilityGranted || !Permissions.screenRecordingGranted {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("系统设置里已经勾选、这里却仍显示未授权？说明本进程启动时授权还没生效（macOS 对辅助功能/屏幕录制是「启动时判定」）。点下面按钮重启 App 即可，设置与翻译历史不受影响。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("重启 App 使权限生效") { AppRelauncher.relaunch() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                }
                .id(permissionTick)

                Text("自动化测试：\(automationStatus)").font(.caption).foregroundStyle(.secondary)
            }
            .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
                permissionTick += 1
            }

            Section("浏览器脚本开关（可一键开启，不用找菜单）") {
                ForEach(BrowserSwitchEnabler.manageable, id: \.bundleID) { item in
                    BrowserSwitchRow(name: item.name, bundleID: item.bundleID)
                }
                Text("Chrome 152+ 的这个开关只能**人手点一次**（外部写入与自动点击均被忽略）：把 Chrome 切到前台 → 屏幕顶部菜单栏「显示」→「开发者」→「允许 Apple 事件中的 JavaScript」。点完按「检测」确认。Safari 可用「一键开启」。首次检测/翻译时会弹「LingoOS 想要控制 …」，点「好」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("关于") {
                LabeledContent("版本", value: Self.version)
                LabeledContent("构建", value: Self.build)
                LabeledContent("运行位置", value: Bundle.main.bundlePath)
                Text("所有内容仅在本机处理；除你选择的云端后端外，不会上传任何数据。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func permissionRow(name: String, detail: String, granted: Bool?, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let granted {
                    Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(granted ? .green : .red)
                } else {
                    Image(systemName: "questionmark.circle")
                        .foregroundStyle(.secondary)
                }
                Text(name).font(.body)
                Spacer()
                Button("打开设置") { action() }
            }
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }
    private static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    private func runSelfTest() {
        testing = true
        Task {
            report = await SelfTest.runAll()
            testing = false
        }
    }

    /// Kicks the SwiftUI `.translationTask` path, which is what makes macOS offer the download.
    private func downloadLanguagePair() {
        testing = true
        downloadStatus = "正在请求 系统…如果弹出下载提示请点「下载」。"
        let source = settings.sourceLanguage?.localeLanguage ?? Locale.Language(identifier: "en")
        let target = settings.targetLanguage.localeLanguage
        Task {
            do {
                let result = try await AppleTranslationBridge.shared.translate(
                    ["Hello, world."], source: source, target: target, timeout: 300)
                downloadStatus = "语言包已就绪。示例：Hello, world. → \(result.first ?? "?")"
            } catch {
                downloadStatus = "失败：\(error.localizedDescription)"
            }
            testing = false
        }
    }
}

// MARK: - Browser switch row

private struct BrowserSwitchRow: View {
    let name: String
    let bundleID: String
    @State private var enabled = false
    @State private var busy = false
    @State private var probeResult: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(enabled ? .green : .secondary)
            Text(name).font(.callout)
            if let probeResult {
                Text(probeResult).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("一键开启") {
                BrowserSwitchEnabler.enable(bundleID: bundleID)
                refresh()
            }
            .buttonStyle(.bordered)
            .disabled(enabled || busy)

            Button("检测") {
                Task { probeResult = await BrowserSwitchEnabler.probe(bundleID: bundleID) }
            }
            .buttonStyle(.borderless)

            Button(busy ? "重启中…" : "重启浏览器生效") {
                busy = true
                Task {
                    await BrowserSwitchEnabler.relaunch(bundleID: bundleID)
                    busy = false
                    refresh()
                }
            }
            .buttonStyle(.bordered)
            .disabled(busy)
        }
        .onAppear { refresh() }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in refresh() }
    }

    private func refresh() {
        enabled = BrowserSwitchEnabler.isEnabled(bundleID: bundleID)
    }
}


// MARK: - Site rules editor

private struct SiteRulesEditor: View {
    @State private var rules: [SiteRule] = SiteRuleStore.rules
    @State private var newDomain = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach($rules) { $rule in
                HStack(spacing: 8) {
                    Text(rule.domain)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(maxWidth: 160, alignment: .leading)
                    Toggle("自动翻译", isOn: $rule.auto)
                        .toggleStyle(.switch)
                        .font(.system(size: 11))
                    Picker("", selection: $rule.mode) {
                        ForEach(InjectStyle.allCases) { style in Text(style.displayName).tag(style) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    Button {
                        rules.removeAll { $0.id == rule.id }
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                }
            }
            HStack {
                TextField("域名，如 sellercentral.amazon.com", text: $newDomain)
                    .textFieldStyle(.roundedBorder)
                Button("添加") {
                    let domain = newDomain.trimmingCharacters(in: .whitespaces)
                    guard !domain.isEmpty, !rules.contains(where: { $0.domain == domain }) else { return }
                    rules.append(SiteRule(domain: domain))
                    newDomain = ""
                }
            }
            Text("匹配该域名（含子域）的网页在前台时会自动按所选模式翻译；增量内容（SPA/AJAX）也会继续自动翻译。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onChange(of: rules) { _, newValue in SiteRuleStore.rules = newValue }
    }
}

private struct CustomSelectionActionsEditor: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var title = ""
    @State private var icon = "wand.and.stars"
    @State private var prompt = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if settings.customSelectionActions.isEmpty {
                Text("当前没有自定义动作，可在下方添加，或恢复默认示例。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach($settings.customSelectionActions) { $action in
                    HStack(alignment: .top, spacing: 10) {
                        Toggle("", isOn: $action.enabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        Image(systemName: action.icon)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(action.title)
                                .font(.callout.weight(.medium))
                            Text(action.prompt)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Button {
                            settings.customSelectionActions.removeAll { $0.id == action.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 2)
                }
            }

            Divider()

            HStack(spacing: 8) {
                TextField("按钮名称（如：提炼要点）", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
                Picker("图标", selection: $icon) {
                    ForEach(CustomSelectionAction.iconChoices, id: \.self) { symbol in
                        Label(symbol, systemImage: symbol).tag(symbol)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                Spacer()
            }

            TextField("Prompt 指令（例如：请用三点总结核心结论，并列出待办事项）", text: $prompt)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("添加动作") {
                    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanTitle.isEmpty, !cleanPrompt.isEmpty else { return }
                    settings.customSelectionActions.append(
                        CustomSelectionAction(title: cleanTitle, icon: icon, prompt: cleanPrompt)
                    )
                    title = ""
                    prompt = ""
                }
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("恢复默认示例") {
                    settings.customSelectionActions = CustomSelectionAction.defaultActions
                }
                .buttonStyle(.borderless)
            }
            Text("启用的前 2 个自定义动作会直接显示在划词工具条上，更多动作收入工具条右侧「…」菜单。拖动任意浮层会自动固定。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
