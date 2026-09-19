import SwiftUI
import AppKit

struct HomePane: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var overlay = GlobalOverlayController.shared
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("YOUR MAC, IN YOUR LANGUAGE.").font(.system(size: 10, weight: .semibold)).tracking(2.5).foregroundStyle(LingoTheme.accent)
                        Text("让整个 Mac，\n都说你的语言。").font(.system(size: 34, weight: .bold)).lineSpacing(6)
                        Text("看到哪里，翻译哪里。写下想法，自然表达。")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button { TextWorkspaceModel.shared.mode = .read; state.mainPane = .editor } label: { Label("开始体验翻译", systemImage: "character.bubble") }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                            Text("输入内容 → 翻译 → 使用结果").font(.system(size: 11)).foregroundStyle(.secondary)
                        }.padding(.top, 8)
                    }
                    Spacer()
                    ZStack {
                        Circle().fill(LingoTheme.accent.opacity(0.045)).frame(width: 194, height: 194)
                        Circle().stroke(LingoTheme.accent.opacity(0.10), lineWidth: 1).frame(width: 158, height: 158)
                        LingoMark(size: 94).rotationEffect(.degrees(-8)).shadow(color: LingoTheme.accent.opacity(0.22), radius: 24, y: 14)
                        Text("Hello, 世界").font(.system(size: 12, weight: .medium)).padding(.horizontal, 13).padding(.vertical, 9)
                            .background(.regularMaterial, in: Capsule()).offset(x: 18, y: 67)
                    }.frame(width: 215)
                }.padding(26).frame(maxWidth: .infinity)
                    .background(LinearGradient(colors: [LingoTheme.accent.opacity(0.045), Color.purple.opacity(0.025)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 20))
                HStack {
                    Text("在每一种场景，自在表达").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("READ  /  WRITE  /  TRANSLATE").font(.system(size: 9, weight: .medium)).tracking(1.5).foregroundStyle(.tertiary)
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                    feature("划词与替换", "选中文字，即刻看懂\n译文一键替换或插入", "cursorarrow", "阅读模式", settings.hotkeyPanel.displayString) { TextWorkspaceModel.shared.mode = .read; state.mainPane = .editor }
                    feature("输入翻译", "用中文写出地道外语\n自然、商务、礼貌等五种语气", "square.and.pencil", "写作模式", "⌥↩") { TextWorkspaceModel.shared.mode = .write; state.mainPane = .editor }
                    feature("网页原生翻译", "原文、双语、悬停自由切换\n记住网站，自动翻译新内容", "globe", "网页模式", "") { state.mainPane = .websites }
                    feature("截图翻译", "框选图片、游戏或远程桌面\n识别文字，原处查看译文", "viewfinder", "OCR 模式", "⌥S") { state.mainPane = .screen }
                    feature("文档阅读与编辑", "WPS 选区预览、确认写回\n悬停阅读，按需导出译本", "doc.text", "文档模式", "") { state.mainPane = .documents }
                    feature("AI 理解", "解释、总结、润色与回复\n结合术语，理解真正含义", "sparkles", "AI 增强", "") { state.mainPane = .ai }
                }
                HStack(spacing: 14) {
                    Image(systemName: "rectangle.2.swap").font(.system(size: 23)).foregroundStyle(LingoTheme.accent)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("给当前应用，加一层双语字幕").font(.system(size: 13, weight: .semibold))
                        Text(overlay.statusMessage).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("打开屏幕与应用 →") { state.mainPane = .screen }.buttonStyle(.bordered)
                }.lingoCard()
                HStack {
                    Label("按使用场景申请权限", systemImage: "lock.shield").font(.system(size: 10)).foregroundStyle(.secondary)
                    Spacer()
                    Button("管理语言与翻译引擎 →") { state.mainPane = .settings }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(LingoTheme.accent)
                }
            }.padding(28)
        }
    }
    private func feature(_ title: String, _ text: String, _ icon: String, _ mode: String, _ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Image(systemName: icon).font(.system(size: 20)).foregroundStyle(LingoTheme.accent)
                        .frame(width: 40, height: 40).background(LingoTheme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
                    Spacer()
                    Text(key.isEmpty ? "↗" : key).font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
                }
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
                Text(text).font(.system(size: 11)).lineSpacing(5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(mode).font(.system(size: 9, weight: .medium)).foregroundStyle(LingoTheme.accent.opacity(0.8))
            }.frame(maxWidth: .infinity, alignment: .leading).lingoCard().contentShape(Rectangle())
        }.buttonStyle(.plain)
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
