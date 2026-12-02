import AppKit
import SwiftUI

/// Process entry point.
///
/// Classic AppKit lifecycle on purpose: the UI is a single main window plus a floating capsule,
/// both created on demand by `AppDelegate`. A SwiftUI `App`/`Scene` would force a Dock window or
/// a menu-bar popover, neither of which matches this design.
///
/// CLI modes (used by diagnostics and CI-less verification):
///
///     LingoOS --selftest           run the offline checks and exit
///     LingoOS --dump-js            print the injected browser JavaScript
///     LingoOS --dump-applescript   print the generated AppleScript wrappers
@main
enum LingoOSMain {

    static func main() {
        if CommandLine.arguments.contains("--wechat-selection-check") { WeChatSelectionCheck.runCLI(); return }
        if CommandLine.arguments.contains("--selection-writeback-check") { SelectionWritebackCheck.runCLI(); return }
        if CommandLine.arguments.contains("--caption-audio-check") { CaptionAudioCheck.runCLI(); return }
        if CommandLine.arguments.contains("--office-reading-check") { OfficeReadingCheck.runCLI(); return }
        if CommandLine.arguments.contains("--office-integration-check") { OfficeIntegrationCheck.runCLI(); return }
        if CommandLine.arguments.contains("--regression") { RuntimeRegression.runCLI(); return }
        if let i = CommandLine.arguments.firstIndex(of: "--render-web-toolbar"), i + 1 < CommandLine.arguments.count {
            RuntimeRegression.renderWebToolbar(to: CommandLine.arguments[i + 1],
                expanded: CommandLine.arguments.contains("--expanded"), narrow: CommandLine.arguments.contains("--narrow"))
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render-workspace"), i + 1 < CommandLine.arguments.count {
            _ = NSApplication.shared
            let surface = CommandLine.arguments.firstIndex(of: "--surface").flatMap {
                $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil
            } ?? "home"
            var view: AnyView
            var size = NSSize(width: 1140, height: 850)
            if surface.hasPrefix("live-caption") {
                let controller = LiveCaptionsController(preferences: nil,
                    target: TargetLanguage.find(surface.contains("same") ? "en" : "zh-Hans")!,
                    timingScale: surface.contains("draft") ? 100 : 0.01,
                    translation: { text, _, _ in text.contains("tomorrow") ? "我们明天讨论细节。" : "项目进展顺利。" })
                controller.sourceLocale = "en-US"
                controller.prepareTranscriptTask()
                controller.receiveTranscript(surface.contains("draft") ? "The project is" : "The project is going well. We will discuss the details tomorrow.")
                if surface.contains("bar") {
                    view = AnyView(CaptionsBarView(controller: controller))
                    size = NSSize(width: 820, height: 240)
                } else {
                    view = AnyView(LivePane(captions: controller).background(LingoTheme.canvas).tint(LingoTheme.accent))
                    size = NSSize(width: surface.contains("narrow") ? 620 : 1000, height: 850)
                }
            } else if surface.hasPrefix("live-failed") {
                let controller = LiveCaptionsController()
                controller.fail(LiveCaptionsIssue.recognition(NSError(domain: "kLSRErrorDomain", code: 201,
                    userInfo: [NSLocalizedDescriptionKey: "Siri and Dictation are disabled"])))
                view = AnyView(LivePane(captions: controller).environmentObject(AppSettings.shared)
                    .background(LingoTheme.canvas).tint(LingoTheme.accent))
                size = NSSize(width: surface.contains("narrow") ? 620 : 1000, height: 850)
            } else if surface.hasPrefix("office-toolbar") {
                let selection = surface.contains("selection") || surface.contains("result")
                var result: SelectionCardModel?
                if surface.contains("result") {
                    let card = SelectionCardModel(source: "Hello world. The project is going well. Second paragraph stays unchanged.", canWrite: true)
                    card.translation = surface.contains("long") ? String(repeating: "这是一段较长的翻译结果，用于检查滚动区域是否保持清晰，以及底部按钮是否始终可用。", count: 22) : "你好，世界。项目进展顺利。第二段保持不变。"
                    card.state = surface.contains("loading") ? .loading : surface.contains("failed") ? .failed : .done
                    card.error = surface.contains("failed") ? "翻译服务暂时没有响应，请重试。" : nil
                    card.editingTranslation = surface.contains("editing")
                    result = card
                }
                let controller = OfficeReadingController.preview(phase: surface.contains("loading") ? .translating : surface.contains("failed") ? .failed : .ready, selection: selection, result: result)
                view = AnyView(OfficeReadingToolbar(controller: controller, page: controller.page))
                let width: CGFloat = surface.contains("narrow") ? 460 : 660
                size = NSSize(width: width, height: OfficeReadingController.panelHeight(width: width, result: result))
            } else if surface == "office-hover" {
                let text = "The procurement principle is to select a main weighing device and a small parcel workstation based on the warehouse's actual requirements."
                view = AnyView(OfficeHoverBubble(text: text))
                size = OfficeHoverBubble.size(text: text, visible: CGSize(width: 1000, height: 800))
            } else if surface.hasPrefix("capsule") {
                let expanded = surface.contains("expanded")
                let pill = surface.contains("pill")
                AppSettings.shared.capsuleStyle = pill ? .pill : .alien
                if pill {
                    AppSettings.shared.capsuleDockEdge = surface.contains("left") ? .leading : .trailing
                }
                if surface.contains("busy") {
                    _ = QuickActionStatus.shared.begin("正在翻译", detail: "正在理解当前内容…")
                } else if surface.contains("ready") {
                    let token = QuickActionStatus.shared.begin("翻译完成")
                    QuickActionStatus.shared.finish(token, result: "翻译已经完成。")
                } else if surface.contains("failed") {
                    let token = QuickActionStatus.shared.begin("翻译失败")
                    QuickActionStatus.shared.fail(token, message: "暂时无法连接翻译服务。")
                }
                AppState.shared.capsuleExpanded = expanded
                view = AnyView(CapsuleView().environmentObject(AppState.shared).environmentObject(AppSettings.shared))
                size = expanded ? CapsuleController.expandedSize : CapsuleController.currentCompactSize
            } else if surface == "menu" {
                view = AnyView(MenuBarView().environmentObject(AppState.shared).environmentObject(AppSettings.shared))
                size = NSSize(width: 332, height: 500)
            } else if surface.hasPrefix("selection-toolbar") {
                let model = SelectionToolbarModel()
                model.editable = surface.contains("editable")
                model.pinned = surface.contains("pinned")
                model.appName = "公开示例"
                if surface.contains("custom") {
                    model.customActions = CustomSelectionAction.defaultActions
                }
                view = AnyView(SelectionToolbarView(model: model, onAction: { _ in }, onClose: {}))
                size = SelectionToolbarController.size(editable: model.editable, customCount: model.customActions.count)
            } else if surface == "selection-dict" {
                let model = SelectionCardModel(source: "ephemeral", operation: .translate, canWrite: false)
                model.translation = "短暂的；转瞬即逝的"
                model.targetLanguageCode = "zh-Hans"
                model.targetDescription = "Safari · 原选区"
                model.dictionaryEntry = DictionaryEntry(
                    word: "ephemeral",
                    phoneticUS: "/ɪˈfem.ər.əl/",
                    phoneticUK: "/ɪˈfem.ər.əl/",
                    definitions: [
                        DictionaryEntry.Definition(partOfSpeech: "adj.", meanings: ["短暂的", "转瞬即逝的", "朝生暮死的"]),
                        DictionaryEntry.Definition(partOfSpeech: "n.", meanings: ["寿命极短的事物"])
                    ],
                    phrases: [DictionaryEntry.Phrase(phrase: "ephemeral beauty", meaning: "转瞬即逝的美")],
                    examples: [DictionaryEntry.Example(source: "Fame in the digital age is often ephemeral.", translation: "数字时代的名气往往转瞬即逝。")],
                    synonyms: ["transient", "fleeting", "short-lived"],
                    sourceLabel: "AI 词典"
                )
                model.showMultiEngine = true
                model.engineComparisons = [
                    .init(id: .apple, displayName: "Apple", state: .done("短暂的")),
                    .init(id: .deepL, displayName: "DeepL", state: .done("转瞬即逝")),
                    .init(id: .openAI, displayName: "LLM", state: .done("短暂的；转瞬即逝的"))
                ]
                model.state = .done
                view = AnyView(SelectionCardView(model: model).environmentObject(AppState.shared).environmentObject(AppSettings.shared))
                size = NSSize(width: 480, height: 620)
            } else if surface.hasPrefix("selection") {
                let long = surface == "selection-long"
                let editable = surface == "selection-editable" || surface == "selection-editing"
                let operation: SelectionAction = editable ? .replace : (surface.contains("explain") ? .explain : (surface == "selection-summary" ? .summarize : .translate))
                let model = SelectionCardModel(source: long ? String(repeating: "已恢复并安装。胶囊现在支持划词、输入和截图翻译，展开可查看状态、错误和最近译文。", count: 12) : "A more open world builds a brighter future.", operation: operation, canWrite: editable)
                model.translation = operation == .explain
                    ? "这句话强调开放与合作会扩大机会，并让更多人共同参与未来建设。"
                    : (long ? String(repeating: "已恢复并安装。胶囊现在支持：直接划词、输入、截图翻译；展开查看状态、错误和最近译文；复制译文，重新打开结果浮层。", count: 15) : "一个更加开放的世界，将创造更美好的未来。")
                if operation == .summarize {
                    model.isPageSummary = true
                    model.translation = "一句话概括：LingoOS 是一款原生 macOS 翻译与阅读工具，支持网页原位翻译、文档阅读、划词、截图 OCR 与实时字幕。\n\n要点：\n- 零第三方运行时依赖，基于 SwiftUI、AppKit、Vision 与 Apple Translation 构建。\n- 网页与文档支持原文、悬停、双语、模糊学习与整页译文多种显示模式。\n- 仅本地模式严格使用离线 Apple 翻译，不向云端发送内容。"
                } else if operation == .translate {
                    model.explanation = "这句话强调开放与合作如何创造共同的未来。"
                }
                if surface.contains("chat") {
                    model.conversation = [
                        ExplanationMessage(role: .user, text: "这里的 open world 是技术语境吗？"),
                        ExplanationMessage(role: .assistant, text: "从这句话本身看，它更像开放、包容的社会语境；如果配合页面截图，我可以进一步判断。"),
                    ]
                }
                model.targetLanguageCode = "zh-Hans"
                model.targetDescription = operation == .summarize ? "示例文档 · 页面总结" : "LingoOS-Office-check.docx · 原选区"
                if editable { model.targetDescription = "原选区"; model.insertionTitle = "保留原文并插入" }
                model.editingTranslation = surface == "selection-editing"
                model.isHover = surface == "selection-hover"
                if model.isHover { model.targetDescription = "LingoOS-Office-check.docx · 当前行（局部识别）"; model.explanation = nil }
                model.state = .done
                view = AnyView(SelectionCardView(model: model).environmentObject(AppState.shared).environmentObject(AppSettings.shared))
                size = model.isHover ? NSSize(width: 400, height: 340) : (operation == .explain || operation == .summarize) ? NSSize(width: 460, height: 620) : NSSize(width: 460, height: 480)
            } else if surface == "ocr" || surface == "ocr-long" || surface == "ocr-narrow" {
                let lines = surface == "ocr" ? ["好想法，改变这个世界。"] :
                    ["已修复并安装：", String(repeating: "按住顶部标题栏可拖动浮层。长文本可滚动查看，底部按钮固定，窗口支持调整大小。", count: 12)]
                let region = NSRect(x: 100, y: 100, width: surface == "ocr-narrow" ? 28 : 420, height: 30)
                size = RegionOCRController.resultFrame(lines: lines, region: region,
                    visible: NSRect(x: 0, y: 0, width: 1440, height: 900)).size
                view = AnyView(RegionResultView(lines: lines, onClose: {}))
            } else if surface == "input" {
                let model = ComposerModel(source: "这个项目进展顺利，我们下周见。")
                model.output = "The project is going well. See you next week."
                model.backTranslationTargetName = "简体中文"
                model.backTranslation = "这个项目进展顺利。下周见。"
                model.targetName = "英语"; model.state = .done
                view = AnyView(ComposerCardView(model: model).environmentObject(AppSettings.shared))
                size = NSSize(width: 420, height: 410)
            } else if surface == "ocr-extract" {
                let model = RegionResultModel(
                    mode: .extractOnly,
                    rawLines: [],
                    sourceLines: ["First extracted paragraph with smart line unwrap.", "Second clean paragraph."],
                    translatedLines: [],
                    smartUnwrap: true,
                    displayTab: .original
                )
                view = AnyView(RegionOCRResultPanelView(model: model, onClose: {}))
                size = NSSize(width: 440, height: 260)
            } else if surface == "settings-backend" {
                view = AnyView(BackendTab().environmentObject(AppSettings.shared))
                size = NSSize(width: 860, height: 760)
            } else if surface.hasPrefix("ai-chat") {
                let model = AIAssistantModel()
                model.subject = "这份采购方案下周需要提交给海外团队评审。"
                model.contextExpanded = false
                model.messages = [
                    ExplanationMessage(role: .user, text: "请总结重点，并告诉我还缺什么。"),
                    ExplanationMessage(role: .assistant, text: "目前重点是交付时间和设备选型。建议补充预算范围、负责人以及验收标准。"),
                    ExplanationMessage(role: .user, text: "语气改得更适合发给管理层。"),
                    ExplanationMessage(role: .assistant, text: "建议以决策事项开头，再列出风险与需要管理层确认的三个问题。"),
                ]
                view = AnyView(AIPane(model: model)
                    .environmentObject(AppState.shared).environmentObject(AppSettings.shared)
                    .background(LingoTheme.canvas).tint(LingoTheme.accent))
                size = NSSize(width: 930, height: surface.contains("short") ? 620 : 850)
            } else if surface == "onboarding" {
                view = AnyView(OnboardingView()
                    .environmentObject(AppState.shared)
                    .environmentObject(AppSettings.shared))
                size = NSSize(width: 680, height: 540)
            } else {
                AppState.shared.mainPane = AppState.MainPane(rawValue: surface) ?? .home
                view = AnyView(MainView().environmentObject(AppState.shared).environmentObject(AppSettings.shared))
            }
            let host = NSHostingView(rootView: view)
            let frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.frame = frame
            window.orderFrontRegardless()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            host.layoutSubtreeIfNeeded()
            if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: bitmap)
                if let data = bitmap.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                }
            }
            window.orderOut(nil)
            return
        }
        if CommandLine.arguments.contains("--selftest") {
            SelfTest.runCLI()
            return
        }
        if CommandLine.arguments.contains("--dump-js") {
            SelfTest.dumpJS()
            return
        }
        if CommandLine.arguments.contains("--dump-applescript") {
            SelfTest.dumpAppleScript()
            return
        }

        // --relaunch-browser <bundleID>: write the JS-from-Apple-Events pref and bounce the
        // browser, under the app's own TCC identity (this is what triggers the one-time
        // "PageTranslator wants to control <Browser>" prompt).
        if let idx = CommandLine.arguments.firstIndex(of: "--relaunch-browser"),
           idx + 1 < CommandLine.arguments.count {
            let bundleID = CommandLine.arguments[idx + 1]
            _ = NSApplication.shared
            let done = DispatchSemaphore(value: 0)
            Task { @MainActor in
                BrowserSwitchEnabler.enable(bundleID: bundleID)
                await BrowserSwitchEnabler.relaunch(bundleID: bundleID)
                done.signal()
            }
            while done.wait(timeout: .now() + 0.2) == .timedOut {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
            }
            exit(0)
        }

        // --render-capsule <out.png> [--expanded]: offscreen render for visual QA.
        if CommandLine.arguments.contains("--render-capsule") {
            let expanded = CommandLine.arguments.contains("--expanded")
            let state = AppState.shared
            state.capsuleExpanded = expanded
            let view = CapsuleView()
                .environmentObject(state)
                .environmentObject(AppSettings.shared)
                .frame(width: CapsuleController.compactSize.width, height: expanded ? CapsuleController.expandedSize.height : CapsuleController.compactSize.height)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            if let cg = renderer.cgImage {
                let rep = NSBitmapImageRep(cgImage: cg)
                if let data = rep.representation(using: .png, properties: [:]),
                   let idx = CommandLine.arguments.firstIndex(of: "--render-capsule"),
                   idx + 1 < CommandLine.arguments.count {
                    try? data.write(to: URL(fileURLWithPath: CommandLine.arguments[idx + 1]))
                    print("rendered")
                }
            }
            exit(0)
        }

        // --office-copy: produce a format-preserving translated copy of the front document.
        if CommandLine.arguments.contains("--office-copy") {
            _ = NSApplication.shared
            let done = DispatchSemaphore(value: 0)
            Task {
                defer { done.signal() }
                let args = CommandLine.arguments
                var path: String?
                if let idx = args.firstIndex(of: "--office-copy"), idx + 1 < args.count,
                   FileManager.default.fileExists(atPath: args[idx + 1]) {
                    path = args[idx + 1]
                }
                if path == nil, let front = CaptureRouter.frontApp() {
                    path = await DocumentCapture.resolvePath(frontBundleID: front.bundleID)
                }
                guard let path else {
                    print("NO_DOCUMENT")
                    return
                }
                let inPlace = args.contains("--inplace")
                let ext = (path as NSString).pathExtension.lowercased()
                do {
                    let written = try await OfficeRewriter.translatedCopy(path: path, ext: ext, languageSuffix: "en", inPlace: inPlace) { texts in
                        let result = try await TranslateRouter.translate(texts: texts,
                                                                         source: TargetLanguage.find("zh-Hans"),
                                                                         target: TargetLanguage.find("en")!,
                                                                         preferred: .openAI,
                                                                         fallbackToApple: true,
                                                                         config: AppSettings.shared.providerConfig)
                        return result.texts
                    }
                    print("COPY_OK \(written.url.path)")
                    if args.contains("--then-rollback") {
                        let back = try await OfficeRewriter.translatedCopy(path: path,
                                                                          ext: ext,
                                                                          languageSuffix: "rollback",
                                                                          inPlace: true,
                                                                          replacement: written.sources) { $0 }
                        print("ROLLBACK_OK \(back.url.path)")
                    }
                } catch {
                    print("COPY_FAIL \(error.localizedDescription)")
                }
            }
            while done.wait(timeout: .now() + 0.2) == .timedOut {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
            }
            exit(0)
        }

        // --probe-capture --out <file>: run the full auto capture chain and report exactly which
        // path succeeded or why each failed (used to diagnose apps like WPS Office).
        if CommandLine.arguments.contains("--probe-capture") {
            _ = NSApplication.shared
            let outPath = CommandLine.arguments.firstIndex(of: "--out").flatMap {
                $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil
            } ?? "/tmp/pt-capture-probe.txt"
            let done = DispatchSemaphore(value: 0)
            Task {
                var lines: [String] = []
                let front = CaptureRouter.frontApp()
                lines.append("front=\(front?.name ?? "-") (\(front?.bundleID ?? "-"))")
                if let front {
                    let wtitle = DocumentCapture.frontWindowTitle(front.bundleID)
                    lines.append("winTitle=\(wtitle ?? "nil")")
                    lines.append("fileName=\(wtitle.flatMap { DocumentCapture.filenameFromTitle($0) } ?? "nil")")
                    let path = await DocumentCapture.resolvePath(frontBundleID: front.bundleID)
                    lines.append("docPath=\(path ?? "nil")")
                    lines.append("mdfindDebug=\(DocumentCapture.lastMdfindDebug)")
                    if let path {
                        let ext = (path as NSString).pathExtension.lowercased()
                        do {
                            let blocks = try DocumentCapture.extractBlocks(path: path, ext: ext, maxBlocks: 60)
                            lines.append("docParse: OK blocks=\(blocks.count) first=\(blocks.first?.prefix(40) ?? "-")")
                        } catch {
                            lines.append("docParse: FAIL \(error.localizedDescription)")
                        }
                    }
                }
                // 1) AX
                do {
                    let page = try await AccessibilityCapture().capture(maxBlocks: 60)
                    lines.append("AX: OK blocks=\(page.blocks.count) chars=\(page.characterCount) first=\(page.blocks.first?.text.prefix(40) ?? "-")")
                } catch {
                    lines.append("AX: FAIL \(error.localizedDescription.prefix(120))")
                }
                // 2) OCR
                do {
                    let page = try await OCRCapture().capture(maxBlocks: 60)
                    lines.append("OCR: OK blocks=\(page.blocks.count) chars=\(page.characterCount) first=\(page.blocks.first?.text.prefix(40) ?? "-")")
                } catch {
                    lines.append("OCR: FAIL \(error.localizedDescription.prefix(120))")
                }
                // 3) auto chain
                do {
                    let page = try await CaptureRouter.capture(preference: .auto, maxBlocks: 60)
                    lines.append("AUTO: OK kind=\(page.kind.rawValue) blocks=\(page.blocks.count) chars=\(page.characterCount)")
                } catch {
                    lines.append("AUTO: FAIL \(error.localizedDescription.prefix(160))")
                }
                try? lines.joined(separator: "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
                done.signal()
            }
            while done.wait(timeout: .now() + 0.2) == .timedOut {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
            }
            exit(0)
        }

        // --probe-browser --out <file>: try the browser-script capture path once and report,
        // so the channel can be verified without driving the UI.
        if CommandLine.arguments.contains("--probe-browser") {
            _ = NSApplication.shared
            let outPath = CommandLine.arguments.firstIndex(of: "--out").flatMap {
                $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil
            } ?? "/tmp/pt-browser-probe.txt"
            let done = DispatchSemaphore(value: 0)
            Task {
                var text = ""
                do {
                    let profile = BrowserScriptCapture.profileForFrontmostApp()
                        ?? BrowserProfile.catalog.first {
                            $0.supportsJavaScript && AppleScriptRunner.isRunning(bundleID: $0.bundleID)
                        }
                    if let profile = profile {
                        let page = try await BrowserScriptCapture(profile: profile).capture(maxBlocks: 60)
                        text = "OK \(profile.displayName) blocks=\(page.blocks.count) chars=\(page.characterCount) title=\(page.title)"
                    } else {
                        text = "FAIL 前台不是可脚本化的浏览器"
                    }
                } catch {
                    text = "FAIL \(error.localizedDescription)"
                }
                try? text.write(toFile: outPath, atomically: true, encoding: .utf8)
                done.signal()
            }
            while done.wait(timeout: .now() + 0.2) == .timedOut {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
            }
            exit(0)
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}
