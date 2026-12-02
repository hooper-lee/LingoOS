import SwiftUI
import AppKit

struct HomePane: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var overlay = GlobalOverlayController.shared
    @ObservedObject private var history = TranslationHistoryStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 16) {
                    LingoMark(size: 48)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("LingoOS")
                            .font(.title.weight(.semibold))
                        Text("原生划词翻译、网页对照、文档阅读与实时语音理解。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        Button {
                            state.showOnboarding = true
                        } label: {
                            Label("使用指引", systemImage: "book")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)

                        Button {
                            state.mainPane = .settings
                        } label: {
                            Label("偏好设置", systemImage: "gearshape")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)

                        Button {
                            TextWorkspaceModel.shared.mode = .read
                            state.mainPane = .editor
                        } label: {
                            Label("开始翻译", systemImage: "character.bubble")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                }
                .lingoCard(padding: 20)

                VStack(alignment: .leading, spacing: 12) {
                    Text("常用场景")
                        .font(.headline)

                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12)
                    ], spacing: 12) {
                        feature(
                            "划词与替换",
                            "选中任意应用文字，即刻翻译、解释或确认写回。",
                            icon: "cursorarrow",
                            key: settings.hotkeyPanel.displayString
                        ) {
                            TextWorkspaceModel.shared.mode = .read
                            state.mainPane = .editor
                        }
                        feature(
                            "输入翻译",
                            "输入中文想法，按自然、商务、礼貌等语气地道输出。",
                            icon: "square.and.pencil",
                            key: "⌥↩"
                        ) {
                            TextWorkspaceModel.shared.mode = .write
                            state.mainPane = .editor
                        }
                        feature(
                            "网页原生翻译",
                            "在原网页切换原文、悬停、双语对照与整页翻译。",
                            icon: "globe",
                            key: settings.hotkeyInject.displayString
                        ) {
                            state.mainPane = .websites
                        }
                        feature(
                            "截图翻译",
                            "框选图片、视频或远程桌面，本地 OCR 原处展示。",
                            icon: "viewfinder",
                            key: "⌥S"
                        ) {
                            state.mainPane = .screen
                        }
                        feature(
                            "文档阅读与编辑",
                            "WPS 可见页悬停阅读、选区替换及整份译本导出。",
                            icon: "doc.text",
                            key: ""
                        ) {
                            state.mainPane = .documents
                        }
                        feature(
                            "AI 理解",
                            "结合上下文与截图，进行解释、总结、润色与追问。",
                            icon: "sparkles",
                            key: ""
                        ) {
                            state.mainPane = .ai
                        }
                    }
                }

                HStack(spacing: 14) {
                    Image(systemName: "rectangle.2.swap")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 36, height: 36)
                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("应用双语覆盖")
                            .font(.headline)
                        Text(overlay.statusMessage)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("前往屏幕与应用") {
                        state.mainPane = .screen
                    }
                    .buttonStyle(.bordered)
                }
                .lingoCard()

                if !history.entries.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("最近翻译", systemImage: "clock.arrow.circlepath")
                                .font(.headline)
                            Spacer()
                            Button("清空") { history.clear() }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(history.entries.prefix(5)) { item in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(item.origin)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(Color.accentColor)
                                        Text("→ \(item.targetLanguageName)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(item.translation)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(2)
                                    Text(item.source)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    TextWorkspaceModel.shared.mode = .read
                                    TextWorkspaceModel.shared.load(source: item.source, output: item.translation)
                                    state.mainPane = .editor
                                }
                                .help("点击载入「阅读与写作」")

                                CopyActionButton(title: "复制", style: .hoverChip, font: .caption) {
                                    item.translation
                                }
                            }
                            .padding(.vertical, 4)
                            if item.id != history.entries.prefix(5).last?.id {
                                Divider()
                            }
                        }
                    }
                    .lingoCard()
                }

                HStack {
                    Label("仅在使用对应场景时按需申请系统权限", systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("管理语言与翻译引擎") {
                        state.mainPane = .settings
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
            .padding(24)
        }
    }

    private func feature(_ title: String, _ text: String, icon: String, key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 32, height: 32)
                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Spacer()
                    if !key.isEmpty {
                        KeycapBadge(text: key)
                    }
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(text)
                    .font(.caption)
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .lingoCard()
        }
        .buttonStyle(MacInteractiveCardButtonStyle())
    }
}

@MainActor enum LingoActions {
    static func inContext(_ action: @escaping @MainActor @Sendable () -> Void) {
        AppDelegate.shared?.closeMenu()
        let previousPane = AppState.shared.mainPane
        let fromCapsule = !(MainWindowController.shared.isWindowOnScreen && NSApp.isActive)
        AppState.shared.contextError = nil
        let target = AppleScriptRunner.frontmostApp()
        MainWindowController.shared.hide()
        target?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard let target, NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else {
                let message = "无法切回原应用。请先切到需要翻译的应用，再使用全局快捷键。"
                let token = QuickActionStatus.shared.begin("无法开始翻译")
                QuickActionStatus.shared.fail(token, message: message)
                if AppSettings.shared.showCapsule && fromCapsule {
                    AppState.shared.capsuleExpanded = true
                    CapsuleController.shared.sync()
                    return
                }
                AppState.shared.contextError = message
                MainWindowController.shared.show(pane: previousPane)
                return
            }
            action()
        }
    }
    static func selection() { inContext { SelectionCardController.shared.showForSelection() } }
    static func writing() { inContext { InputComposerController.shared.start() } }
    static func ocr() { inContext { RegionOCRController.shared.start() } }
    static func ocrExtractOnly() { inContext { RegionOCRController.shared.start(mode: .extractOnly) } }
    static func clipboard() {
        AppDelegate.shared?.closeMenu()
        ClipboardHistoryController.shared.toggle()
    }
    static func global() { inContext { GlobalOverlayController.shared.toggle() } }
    static func web() { inContext { AppState.shared.run(.inject, inCapsule: true) } }
    static func contextualTranslation() {
        inContext {
            TargetMonitor.shared.refresh()
            AppState.shared.readingMode = .translate
            if TargetMonitor.shared.kind == .document,
               let app = AppleScriptRunner.frontmostApp(),
               DocumentCapture.officeBundleIDs.contains(app.bundleIdentifier ?? "") {
                OfficeReadingController.shared.start()
            } else {
                AppState.shared.run(TargetMonitor.shared.preferredMode, inCapsule: true)
            }
        }
    }
    static func officeHover() { inContext { OfficeReadingController.shared.start(mode: .hover) } }
    static func selectionTranslation() {
        inContext {
            SelectionToolbarController.shared.showForSelection()
            SelectionToolbarController.shared.perform(.translate)
        }
    }
    static func exportCurrentDocument() { inContext { AppState.shared.run(.officeCopy, inCapsule: true) } }
    static func contextualSummary() { inContext { AppState.shared.run(.summarize, inCapsule: true) } }
    static func restoreWeb() { inContext { AppState.shared.run(.restore, inCapsule: true) } }
}
