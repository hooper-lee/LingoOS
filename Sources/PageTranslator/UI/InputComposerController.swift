import AppKit
import SwiftUI

/// Writing mode: in any input box, write Chinese (or anything), press ⌥↩, get intent-aware
/// translation in the target language with tone control, then insert it back in place.
@MainActor
final class InputComposerController: NSObject, NSWindowDelegate {

    static let shared = InputComposerController()

    enum Tone: String, CaseIterable, Identifiable {
        case natural = "自然"
        case business = "商务"
        case polite = "礼貌"
        case concise = "简洁"
        case support = "客服"
        var id: String { rawValue }
        var promptHint: String {
            switch self {
            case .natural: return "natural, conversational"
            case .business: return "professional business correspondence"
            case .polite: return "courteous and diplomatic"
            case .concise: return "as concise as possible without losing meaning"
            case .support: return "customer-support tone, helpful and reassuring"
            }
        }
    }

    private var panel: NSPanel?
    private var statusToken: UUID?
    private var activeModel: ComposerModel?
    private var focusedElement: AXUIElement?
    private var targetApp: NSRunningApplication?
    private var writeSession: WriteBackSession?
    private var composeTask: Task<Void, Never>?
    private var backTranslationTask: Task<Void, Never>?
    private var inPlaceTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var keyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var outsideClickMonitor: Any?

    static func stripTrailingSpaces(_ text: String) -> String {
        var result = text
        while let last = result.last, last == " " || last == "\u{00A0}" {
            result.removeLast()
        }
        return result
    }

    static func hasTrailingSpace(_ text: String) -> Bool {
        text.hasSuffix(" ") || text.hasSuffix("\u{00A0}")
    }

    private static func focusedElement(in app: NSRunningApplication) -> (element: AXUIElement, role: String, subrole: String)? {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeBitCast(raw, to: AXUIElement.self)
        var r: CFTypeRef?, sr: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &r)
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &sr)
        return (element, r as? String ?? "", sr as? String ?? "")
    }

    private static func isFocusedSecureField(in app: NSRunningApplication) -> Bool {
        guard let info = focusedElement(in: app) else { return false }
        return info.role == "AXSecureTextField" || info.subrole == "AXSecureTextField"
    }

    private static func hasEditableFocus(in app: NSRunningApplication) -> Bool {
        guard !isFocusedSecureField(in: app) else { return false }
        if let info = focusedElement(in: app) {
            let editableRoles = ["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox", "AXWebArea"]
            if editableRoles.contains(info.role) { return true }
            var valueWritable: DarwinBoolean = false
            var selectedWritable: DarwinBoolean = false
            AXUIElementIsAttributeSettable(info.element, kAXValueAttribute as CFString, &valueWritable)
            AXUIElementIsAttributeSettable(info.element, kAXSelectedTextAttribute as CFString, &selectedWritable)
            if valueWritable.boolValue || selectedWritable.boolValue { return true }
        }
        return NativeTextMenu.item(.paste, in: app) != nil
    }

    private func readInputViaClipboard(in app: NSRunningApplication) async -> String? {
        try? await OfficeClipboardBridge.shared.withClipboard { board, owned in
            guard !app.isTerminated,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return nil }
            board.clearContents()
            owned = board.changeCount

            if let selectAll = NativeTextMenu.item(.selectAll, in: app) {
                AXUIElementPerformAction(selectAll, kAXPressAction as CFString)
            } else {
                OfficeClipboardBridge.key(0, flags: .maskCommand)
            }
            try? await Task.sleep(nanoseconds: 55_000_000)

            if let copy = NativeTextMenu.item(.copy, in: app) {
                AXUIElementPerformAction(copy, kAXPressAction as CFString)
            } else {
                OfficeClipboardBridge.key(8, flags: .maskCommand)
            }

            for _ in 0..<8 {
                try? await Task.sleep(nanoseconds: 40_000_000)
                if board.changeCount != owned {
                    owned = board.changeCount
                    return board.string(forType: .string)
                }
            }
            return nil
        }
    }

    private func replaceInputViaClipboard(_ text: String, in app: NSRunningApplication, activateApp: Bool) async throws {
        guard !app.isTerminated else {
            throw CaptureError.providerUnavailable("原应用已关闭，未写入。")
        }
        if activateApp && NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            app.activate()
            try? await Task.sleep(nanoseconds: 140_000_000)
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            throw CaptureError.providerUnavailable("前台应用已切换，已取消原地替换。")
        }
        try await OfficeClipboardBridge.shared.withClipboard { board, owned in
            board.clearContents()
            guard board.setString(text, forType: .string) else {
                throw CaptureError.providerUnavailable("无法写入剪贴板，未替换。")
            }
            owned = board.changeCount

            if let selectAll = NativeTextMenu.item(.selectAll, in: app) {
                AXUIElementPerformAction(selectAll, kAXPressAction as CFString)
            } else {
                OfficeClipboardBridge.key(0, flags: .maskCommand)
            }
            try await Task.sleep(nanoseconds: 50_000_000)

            if let paste = NativeTextMenu.item(.paste, in: app) {
                AXUIElementPerformAction(paste, kAXPressAction as CFString)
            } else {
                OfficeClipboardBridge.key(9, flags: .maskCommand)
            }
            try await Task.sleep(nanoseconds: 160_000_000)
        }
    }

    func translateFocusedInputInPlace() {
        let settings = AppSettings.shared
        guard settings.tripleSpaceTranslateEnabled else { return }
        guard Permissions.accessibilityGranted else {
            Log.warn("QuickTrigger: triple-space skipped (Accessibility not granted)")
            return
        }
        guard panel?.isVisible != true,
              let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier else { return }

        guard Self.hasEditableFocus(in: front) else {
            Log.info("QuickTrigger: triple-space ignored (no editable focus in \(front.localizedName ?? "?"))")
            return
        }

        inPlaceTask?.cancel()
        inPlaceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 65_000_000)
            guard !Task.isCancelled,
                  !front.isTerminated,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == front.processIdentifier else { return }

            let axSession = WriteBackSession(app: front)
            var usedClipboardRead = false
            let rawValue: String
            if let axVal = axSession?.originalValue, !axVal.isEmpty {
                rawValue = axVal
            } else if let clipVal = await readInputViaClipboard(in: front), !clipVal.isEmpty {
                rawValue = clipVal
                usedClipboardRead = true
            } else {
                Log.info("QuickTrigger: triple-space could not read input value in \(front.localizedName ?? "?")")
                return
            }

            guard Self.hasTrailingSpace(rawValue) else {
                if usedClipboardRead { OfficeClipboardBridge.key(124) }
                Log.info("QuickTrigger: triple-space skipped (no trailing space detected)")
                return
            }

            let cleaned = Self.stripTrailingSpaces(rawValue)
            guard cleaned.count >= 2, cleaned.count <= 4000 else {
                if usedClipboardRead { OfficeClipboardBridge.key(124) }
                return
            }

            let token = QuickActionStatus.shared.begin("空格原地翻译", detail: "正在翻译输入框内容…")
            let target = TargetLanguage.find(settings.writingLanguageCode) ?? settings.targetLanguage
            do {
                let output = try await TranslateRouter.translate(
                    texts: [cleaned],
                    source: nil,
                    target: target,
                    preferred: settings.providerID,
                    fallbackToApple: settings.fallbackToApple,
                    config: settings.providerConfig
                ).texts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !Task.isCancelled else {
                    QuickActionStatus.shared.cancel(token)
                    return
                }
                guard !output.isEmpty else {
                    QuickActionStatus.shared.cancel(token)
                    return
                }
                if output == cleaned {
                    if usedClipboardRead { OfficeClipboardBridge.key(124) }
                    QuickActionStatus.shared.finish(token, result: output, detail: "内容已是\(target.name)")
                    return
                }
                if let axSession, axSession.originalValue != nil, !usedClipboardRead {
                    do {
                        try await axSession.write(output, mode: .replaceInput)
                    } catch {
                        try await replaceInputViaClipboard(output, in: front, activateApp: false)
                    }
                } else {
                    try await replaceInputViaClipboard(output, in: front, activateApp: false)
                }
                TranslationHistoryStore.shared.record(
                    source: cleaned,
                    translation: output,
                    targetLanguageName: target.name,
                    origin: "空格直译"
                )
                QuickActionStatus.shared.finish(token, result: output, detail: "已原地替换 · 按 ⌘Z 可撤销")
                Log.info("QuickTrigger: triple-space replaced input in \(front.localizedName ?? "?")")
            } catch is CancellationError {
                QuickActionStatus.shared.cancel(token)
            } catch {
                Log.warn("QuickTrigger: triple-space failed: \(error.localizedDescription)")
                QuickActionStatus.shared.fail(token, message: error.localizedDescription)
            }
        }
    }

    func start() {
        composeTask?.cancel()
        startTask?.cancel()
        let id = QuickActionStatus.shared.begin("输入翻译", detail: "读取当前输入框…")
        statusToken = id
        guard Permissions.accessibilityGranted else {
            QuickActionStatus.shared.fail(id, message: "需要辅助功能权限，请授权后重新输入翻译。")
            Permissions.requestAccessibility(); return
        }
        guard let front = AppleScriptRunner.frontmostApp(),
              !Self.isFocusedSecureField(in: front) else {
            QuickActionStatus.shared.fail(id, message: "请先在原应用点进输入框并写好内容，再点击输入翻译。")
            AppState.shared.capsuleExpanded = true
            CapsuleController.shared.sync()
            return
        }
        targetApp = front
        writeSession = WriteBackSession(app: front)
        if let element = Self.focusedInputElement(),
           let value = Self.value(of: element),
           !value.trimmingCharacters(in: .whitespaces).isEmpty {
            focusedElement = element
            presentComposer(with: value)
            return
        }

        startTask = Task { @MainActor in
            if Self.hasEditableFocus(in: front),
               let clipVal = await readInputViaClipboard(in: front),
               !clipVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard !Task.isCancelled else { return }
                focusedElement = nil
                presentComposer(with: clipVal)
                return
            }
            guard !Task.isCancelled else { return }
            AppState.shared.notes = ["输入翻译：当前焦点不是有内容的输入框。先点进输入框写点内容再按 ⌥↩。"]
            QuickActionStatus.shared.fail(id, message: "请先在原应用点进输入框并写好内容，再点击输入翻译。")
            AppState.shared.capsuleExpanded = true
            CapsuleController.shared.sync()
        }
    }

    private func presentComposer(with value: String) {
        let model = ComposerModel(source: value)
        activeModel = model
        let panel = ensurePanel()
        (panel.contentViewController as? NSHostingController<AnyView>)?.rootView =
            AnyView(ComposerCardView(model: model)
                .environmentObject(AppSettings.shared))
        positionNearCursor(panel)
        panel.orderFrontRegardless()
        installKeyMonitor()
        composeTask?.cancel()
        composeTask = Task { await compose(model: model) }
    }

    func compose(model: ComposerModel) async {
        backTranslationTask?.cancel()
        let id = QuickActionStatus.shared.begin("输入翻译")
        statusToken = id
        model.state = .loading
        model.backTranslation = ""
        model.backTranslationLoading = false
        model.backTranslationTargetName = ""
        let settings = AppSettings.shared
        let target = TargetLanguage.find(settings.writingLanguageCode) ?? settings.targetLanguage
        let generation = UUID()
        model.generation = generation
        model.error = nil
        model.targetName = target.name
        do {
            let output: String
            if model.tone == .natural {
                output = try await TranslateRouter.translate(texts: [model.source], source: nil, target: target,
                    preferred: settings.providerID, fallbackToApple: settings.fallbackToApple,
                    config: settings.providerConfig).texts.first ?? ""
            } else {
                output = try await OpenAICompatibleProvider().compose(
                    model.source, tone: model.tone, target: target, config: settings.providerConfig)
            }
            guard model.generation == generation, !Task.isCancelled else { return }
            model.output = output
            model.state = .done
            TranslationHistoryStore.shared.record(
                source: model.source,
                translation: output,
                targetLanguageName: target.name,
                origin: "输入"
            )
            QuickActionStatus.shared.finish(id, result: output) { [weak self] in self?.panel?.orderFrontRegardless() }
            if settings.inputBackTranslationEnabled && !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                startBackTranslation(model: model, output: output, outputLanguage: target, generation: generation)
            }
        } catch {
            guard model.generation == generation, !Task.isCancelled else { return }
            QuickActionStatus.shared.fail(id, message: error.localizedDescription)
            model.error = error.localizedDescription
            model.state = .failed
        }
    }

    private func startBackTranslation(model: ComposerModel,
                                      output: String,
                                      outputLanguage: TargetLanguage,
                                      generation: UUID) {
        let settings = AppSettings.shared
        let backTarget: TargetLanguage
        if let detected = LanguageDetector.detect(from: [model.source]), detected.code != outputLanguage.code {
            backTarget = detected
        } else if outputLanguage.code != "zh-Hans", let zh = TargetLanguage.find("zh-Hans") {
            backTarget = zh
        } else {
            return
        }
        model.backTranslationTargetName = backTarget.name
        model.backTranslationLoading = true
        let config = settings.providerConfig
        let preferred = settings.providerID
        let fallback = settings.fallbackToApple
        backTranslationTask = Task { [weak self, weak model] in
            defer {
                if let self, let model, self.activeModel === model, model.generation == generation {
                    model.backTranslationLoading = false
                }
            }
            do {
                let back = try await TranslateRouter.translate(
                    texts: [output],
                    source: outputLanguage,
                    target: backTarget,
                    preferred: preferred,
                    fallbackToApple: fallback,
                    config: config
                ).texts.first ?? ""
                guard let self, let model, !Task.isCancelled,
                      self.activeModel === model, model.generation == generation else { return }
                model.backTranslation = back.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                // Back-translation is strictly advisory; never block writing.
            }
        }
    }

    func insert(model: ComposerModel) {
        let session = writeSession
        let app = targetApp
        Task {
            do {
                if let session, session.originalValue != nil {
                    do {
                        try await session.write(model.output, mode: .replaceInput)
                        hide()
                        return
                    } catch where app != nil {
                        // Fall through to universal clipboard replacement if AX range/value writeback failed.
                    }
                }
                if let app {
                    try await replaceInputViaClipboard(model.output, in: app, activateApp: true)
                    hide()
                }
            } catch {
                model.error = error.localizedDescription
                model.state = .failed
            }
        }
    }
    func hide() {
        removeKeyMonitor()
        composeTask?.cancel()
        backTranslationTask?.cancel()
        activeModel?.generation = UUID()
        activeModel?.isPinned = false
        activeModel?.backTranslationLoading = false
        QuickActionStatus.shared.cancel(statusToken); panel?.orderOut(nil)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleShortcut(event) ?? false }
            return handled ? nil : event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Task { @MainActor [weak self] in _ = self?.handleShortcut(event) }
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel, panel.isVisible,
                      self.activeModel?.isPinned != true else { return }
                if !panel.frame.contains(NSEvent.mouseLocation) {
                    self.hide()
                }
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor); self.globalKeyMonitor = nil }
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor); self.outsideClickMonitor = nil }
    }

    @discardableResult
    private func handleShortcut(_ event: NSEvent) -> Bool {
        guard panel?.isVisible == true, let model = activeModel else { return false }
        if event.keyCode == 53 { // Esc
            hide()
            return true
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c",
           model.state == .done, !model.output.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(model.output, forType: .string)
            return true
        }
        guard modifiers.isEmpty else { return false }
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Keypad Enter
            if model.state == .done, !model.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                insert(model: model)
                return true
            }
        }
        if let chars = event.charactersIgnoringModifiers,
           let number = Int(chars), (1...Tone.allCases.count).contains(number) {
            let tone = Tone.allCases[number - 1]
            model.tone = tone
            composeTask?.cancel()
            composeTask = Task { await compose(model: model) }
            return true
        }
        return false
    }

    // MARK: - AX helpers

    static func focusedInputElement() -> AXUIElement? {
        guard Permissions.accessibilityGranted,
              let app = AppleScriptRunner.frontmostApp() else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              CFGetTypeID(focused as AnyObject) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeBitCast(focused as AnyObject, to: AXUIElement.self)
        var role: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        let roleString = role as? String ?? ""
        let writable = ["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox", "AXWebArea"]
        guard writable.contains(roleString) else { return nil }
        return element
    }

    static func value(of element: AXUIElement) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = LingoFocusablePanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 340),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let host = NSHostingController(rootView: AnyView(EmptyView()))
        host.sizingOptions = []
        panel.contentViewController = host
        self.panel = panel
        return panel
    }

    private func positionNearCursor(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let size = NSSize(width: 420, height: 410)
        var origin = NSPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height - 16)
        if let visible = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            if origin.y < visible.minY { origin.y = mouse.y + 20 }
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

@MainActor
final class ComposerModel: ObservableObject {
    let source: String
    var generation = UUID()
    @Published var isPinned = false
    @Published var tone: InputComposerController.Tone = .natural
    @Published var output: String = ""
    @Published var backTranslation: String = ""
    @Published var backTranslationLoading = false
    @Published var backTranslationTargetName: String = ""
    @Published var targetName: String = ""
    @Published var error: String?
    @Published var state: State = .idle
    enum State { case idle, loading, done, failed }
    init(source: String) { self.source = source }
}

/// Writing-mode card: source, tone pills, intent-translated output, insert/copy.
struct ComposerCardView: View {
    @ObservedObject var model: ComposerModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                FloatingPanelDragArea(title: "输入翻译", icon: "square.and.pencil", onDrag: { model.isPinned = true })
                Text("→ \(model.targetName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button { model.isPinned.toggle() } label: {
                    Image(systemName: model.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(MacIconButtonStyle(active: model.isPinned))
                .help(model.isPinned ? "取消固定" : "固定输入卡片")
                Button { InputComposerController.shared.hide() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(MacIconButtonStyle())
                .help("关闭输入翻译")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text(model.source)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)

                HStack(spacing: 4) {
                    ForEach(Array(InputComposerController.Tone.allCases.enumerated()), id: \.element.id) { index, tone in
                        Button {
                            model.tone = tone
                            Task { await InputComposerController.shared.compose(model: model) }
                        } label: {
                            Text("\(index + 1) \(tone.rawValue)")
                                .font(.caption.weight(model.tone == tone ? .semibold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(MacHoverButtonStyle(selected: model.tone == tone, cornerRadius: 12))
                    }
                    Spacer()
                }

                Divider()

                ScrollView {
                    Group {
                        switch model.state {
                        case .idle, .loading:
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("正在改写…").font(.callout).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        case .failed:
                            Text(model.error ?? "失败")
                                .font(.callout)
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        case .done:
                            VStack(alignment: .leading, spacing: 10) {
                                Text(model.output)
                                    .font(.body.weight(.medium))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                if model.backTranslationLoading || !model.backTranslation.isEmpty {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 5) {
                                            Image(systemName: "arrow.uturn.backward.circle")
                                                .font(.caption2)
                                                .foregroundStyle(Color.accentColor)
                                            Text(model.backTranslationTargetName.isEmpty
                                                 ? "回译校验"
                                                 : "回译校验 · \(model.backTranslationTargetName)")
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(.secondary)
                                        }
                                        if model.backTranslationLoading {
                                            HStack(spacing: 6) {
                                                ProgressView().controlSize(.mini)
                                                Text("正在回译验证含义…")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                        } else {
                                            Text(model.backTranslation)
                                                .font(.callout)
                                                .foregroundStyle(.secondary)
                                                .textSelection(.enabled)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(9)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .padding(14)

            Divider()

            HStack(spacing: 8) {
                Button("插入") {
                    InputComposerController.shared.insert(model: model)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.state != .done || model.output.isEmpty)

                CopyActionButton(title: "复制", style: .bordered, font: .callout) {
                    model.output
                }
                .disabled(model.state != .done || model.output.isEmpty)

                Button("重译") {
                    Task { await InputComposerController.shared.compose(model: model) }
                }
                .buttonStyle(.bordered)

                Spacer()
                Text("↩ 插入 · 1-5 切语气 · Esc 关闭")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 420)
        .floatingPanelShell(cornerRadius: 14)
    }
}
