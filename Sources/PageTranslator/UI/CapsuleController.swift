import AppKit
import SwiftUI
import Combine
import QuartzCore

enum EdgeDockZone: Equatable {
    case none
    case body
    case translate
    case expand
}

/// Nonactivating quick actions for the current app, with expandable status and results.
@MainActor
final class CapsuleController: NSObject, NSWindowDelegate, ObservableObject {

    static let shared = CapsuleController()

    private var panel: NSPanel?
    private var cancellables = Set<AnyCancellable>()
    private var petHovered = false
    private var roamTask: Task<Void, Never>?
    private var idleActionTask: Task<Void, Never>?
    private var deskPoseTask: Task<Void, Never>?
    private var fileDropTask: Task<Void, Never>?
    private var expandedGlobalMonitor: Any?
    private var expandedLocalMonitor: Any?
    private var isSnappingDockEdge = false
    @Published private(set) var petWalking = false
    @Published private(set) var petTapSequence = 0
    @Published private(set) var petDeskPose = false
    @Published private(set) var isFileDropTargeted = false

    static let supportedDropDocumentExtensions: Set<String> = [
        "docx", "xlsx", "pptx", "pdf", "txt", "md", "rtf", "csv", "json", "xml", "html", "htm"
    ]
    static let supportedDropImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "tiff", "tif", "bmp", "gif"
    ]

    private static let originKey = "pt.capsuleOrigin"
    static let compactSize = NSSize(width: 260, height: 120)
    static let pillSize = NSSize(width: 62, height: 160)
    static let pillTabWidth: CGFloat = 50
    static var pillShadowGutter: CGFloat { pillSize.width - pillTabWidth }
    static let expandedSize = NSSize(width: 368, height: 330)

    static func pillZone(localPoint: CGPoint, dockEdge: CapsuleDockEdge) -> EdgeDockZone {
        guard localPoint.x >= 0, localPoint.x <= pillTabWidth,
              localPoint.y >= 0, localPoint.y <= pillSize.height else { return .none }
        let cx: CGFloat = pillTabWidth / 2 + (dockEdge == .trailing ? 2 : -2)
        if hypot(localPoint.x - cx, localPoint.y - 66) <= 18 { return .translate }
        if hypot(localPoint.x - cx, localPoint.y - 107) <= 16 { return .expand }
        return .body
    }

    static var currentCompactSize: NSSize {
        AppSettings.shared.capsuleStyle == .pill ? pillSize : compactSize
    }

    private static var targetSize: NSSize {
        AppState.shared.capsuleExpanded ? expandedSize : currentCompactSize
    }

    func install() {
        observeVisibility()
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] _ in
                DispatchQueue.main.async { self?.sync() }
            }.store(in: &cancellables)
        }
        observeState()
        observeExpanded()
        observePetRoaming()
        observePetIdleActions()
        sync()
        syncSize()
    }

    /// The capsule is the *idle* form of the app: it exists only while the main window is not
    /// on screen (closed or miniaturized) and the user hasn't disabled it in settings.
    var suspendedForCapture = false

    func sync() {
        let shouldShow = !suspendedForCapture && AppSettings.shared.showCapsule && !(MainWindowController.shared.isWindowOnScreen && NSApp.isActive)
        shouldShow ? show() : hide()
    }

    func toggleVisibility() {
        AppSettings.shared.showCapsule.toggle()
        sync()
    }

    var isVisible: Bool { panel?.isVisible ?? false }
    func contains(_ point: CGPoint) -> Bool { panel?.isVisible == true && panel?.frame.contains(point) == true }

    // MARK: - Show / hide

    func show() {
        let panel = ensurePanel()
        positionIfNeeded(panel)
        panel.orderFrontRegardless()
        // Switching the activation policy (regular <-> accessory) makes AppKit hide the app's
        // windows *asynchronously*, which can clobber the orderFrontRegardless above. Re-assert
        // on the next runloop turn, after the policy change has settled.
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, !self.suspendedForCapture, AppSettings.shared.showCapsule, !(MainWindowController.shared.isWindowOnScreen && NSApp.isActive) else { return }
            panel?.orderFrontRegardless()
        }
    }

    func hide() {
        petWalking = false
        petHovered = false
        stopDeskPose()
        removeExpandedDismissMonitors()
        panel?.orderOut(nil)
    }

    private var stateCancellable: AnyCancellable?

    /// Mirror the state machine into the panel's accessibility label so external tests (and
    /// VoiceOver) can read what the capsule is showing.
    private func observeState() {
        stateCancellable = AppState.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateAccessibilityLabel() }
            }
        QuickActionStatus.shared.objectWillChange
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateAccessibilityLabel() } }
            .store(in: &cancellables)
        updateAccessibilityLabel()
    }

    private func updateAccessibilityLabel() {
        let quick = QuickActionStatus.shared
        let text = AppState.shared.busy ? AppState.shared.capsuleStatusText : quick.title + " · " + quick.detail
        panel?.setAccessibilityLabel(text)
        panel?.title = "LingoOS 外星人宠物"
    }

    /// Grow/shrink keeping the top edge anchored, so expanding never jumps away from the
    /// user's cursor area.
    private func observeExpanded() {
        expandedCancellable = AppState.shared.$capsuleExpanded
            .removeDuplicates()
            .sink { [weak self] expanded in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.syncSize()
                    if expanded {
                        self.installExpandedDismissMonitors()
                    } else {
                        self.removeExpandedDismissMonitors()
                    }
                }
            }
    }

    private func installExpandedDismissMonitors() {
        removeExpandedDismissMonitors()
        expandedGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            DispatchQueue.main.async {
                if AppState.shared.capsuleExpanded {
                    AppState.shared.capsuleExpanded = false
                }
            }
        }
        expandedLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, AppState.shared.capsuleExpanded else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    AppState.shared.capsuleExpanded = false
                    return nil
                }
                return event
            }
            let level = event.window?.level.rawValue ?? 0
            if event.window !== self.panel && level < NSWindow.Level.popUpMenu.rawValue {
                AppState.shared.capsuleExpanded = false
            }
            return event
        }
    }

    private func removeExpandedDismissMonitors() {
        if let monitor = expandedGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            expandedGlobalMonitor = nil
        }
        if let monitor = expandedLocalMonitor {
            NSEvent.removeMonitor(monitor)
            expandedLocalMonitor = nil
        }
    }

    private var expandedCancellable: AnyCancellable?

    func syncSize() {
        guard let panel else { return }
        let target = Self.targetSize
        var frame = panel.frame
        let top = frame.maxY
        let oldMidY = frame.midY
        let oldMinX = frame.minX
        let oldMaxX = frame.maxX
        frame.size = target
        if AppSettings.shared.capsuleStyle == .pill {
            if let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                if AppState.shared.capsuleExpanded {
                    frame.origin.x = AppSettings.shared.capsuleDockEdge == .trailing
                        ? visible.maxX - target.width - 10
                        : visible.minX + 10
                    frame.origin.y = max(visible.minY + 8, min(oldMidY - target.height / 2, visible.maxY - target.height - 8))
                } else {
                    frame.origin.x = AppSettings.shared.capsuleDockEdge == .trailing
                        ? visible.maxX - target.width
                        : visible.minX
                    frame.origin.y = max(visible.minY + 12, min(oldMidY - target.height / 2, visible.maxY - target.height - 12))
                }
            } else {
                frame.origin.y = top - target.height
            }
        } else {
            frame.origin.y = top - target.height
            if let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                let wasCloserToRight = abs(visible.maxX - oldMaxX) < abs(oldMinX - visible.minX)
                frame.origin.x = wasCloserToRight ? oldMaxX - target.width : oldMinX
                frame.origin.x = max(visible.minX + 4, min(frame.origin.x, visible.maxX - target.width - 4))
                if frame.minY < visible.minY { frame.origin.y = visible.minY + 4 }
                if frame.maxY > visible.maxY { frame.origin.y = visible.maxY - target.height - 4 }
            }
        }
        panel.setFrame(frame, display: true)
    }

    func snapPillToScreenEdge(animated: Bool = true) {
        guard AppSettings.shared.capsuleStyle == .pill,
              !AppState.shared.capsuleExpanded,
              let panel,
              let visible = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let newEdge: CapsuleDockEdge = panel.frame.midX < visible.midX ? .leading : .trailing
        if AppSettings.shared.capsuleDockEdge != newEdge {
            isSnappingDockEdge = true
            AppSettings.shared.capsuleDockEdge = newEdge
            isSnappingDockEdge = false
        }
        let targetX = newEdge == .trailing ? visible.maxX - panel.frame.width : visible.minX
        let targetY = max(visible.minY + 12, min(panel.frame.origin.y, visible.maxY - panel.frame.height - 12))
        let targetOrigin = NSPoint(x: targetX, y: targetY)
        let targetFrame = NSRect(origin: targetOrigin, size: panel.frame.size)
        if animated {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.20
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
            }, completionHandler: {
                Task { @MainActor in
                    UserDefaults.standard.set(NSStringFromPoint(targetOrigin), forKey: Self.originKey)
                }
            })
        } else {
            panel.setFrameOrigin(targetOrigin)
            UserDefaults.standard.set(NSStringFromPoint(targetOrigin), forKey: Self.originKey)
        }
    }

    func petWasDragged() {
        petWalking = false
        stopDeskPose()
        clampToVisibleScreen()
    }

    func clampToVisibleScreen() {
        guard let panel else { return }
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            var frame = panel.frame
            let inset: CGFloat = 6
            frame.origin.x = max(visible.minX + inset, min(frame.origin.x, visible.maxX - frame.width - inset))
            frame.origin.y = max(visible.minY + inset, min(frame.origin.y, visible.maxY - frame.height - inset))
            if frame.origin != panel.frame.origin {
                panel.setFrameOrigin(frame.origin)
            }
        }
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: Self.originKey)
    }

    func expandFromPet() {
        stopDeskPose()
        AppState.shared.capsuleExpanded = true
        syncSize()
    }

    func petWasClicked() {
        petWalking = false
        petTapSequence &+= 1
        if petTapSequence % 3 == 1 {
            performDeskPose()
        }
    }

    func setPetHovered(_ hovered: Bool) {
        petHovered = hovered
        if hovered { petWalking = false }
    }

    func stopDeskPose() {
        deskPoseTask?.cancel()
        deskPoseTask = nil
        petDeskPose = false
    }

    func performDeskPose(duration: Duration = .seconds(5.8)) {
        guard !AppState.shared.capsuleExpanded, !AppState.shared.busy,
              AppSettings.shared.capsuleStyle == .alien,
              panel?.isVisible == true else { return }
        deskPoseTask?.cancel()
        petWalking = false
        petDeskPose = true
        deskPoseTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            guard !Task.isCancelled else { return }
            self?.petDeskPose = false
            self?.deskPoseTask = nil
        }
    }

    private func observePetIdleActions() {
        guard !CommandLine.arguments.contains("--regression") else { return }
        idleActionTask?.cancel()
        idleActionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(9)) } catch { return }
            while !Task.isCancelled {
                guard let self else { return }
                if !AppState.shared.capsuleExpanded, !AppState.shared.busy,
                   AppSettings.shared.capsuleStyle == .alien,
                   self.panel?.isVisible == true, !self.petHovered, !self.petWalking {
                    self.performDeskPose()
                    do { try await Task.sleep(for: .seconds(Double.random(in: 42...72))) } catch { return }
                } else {
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                }
            }
        }
    }

    private func observePetRoaming() {
        guard !CommandLine.arguments.contains("--regression") else { return }
        roamTask?.cancel()
        roamTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            while !Task.isCancelled {
                await self?.roamOneStep()
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
            }
        }
    }

    private func roamOneStep() async {
        guard AppSettings.shared.capsuleStyle == .alien,
              AppSettings.shared.petRoaming,
              !AppState.shared.capsuleExpanded,
              !petDeskPose,
              let panel, panel.isVisible,
              !panel.frame.contains(NSEvent.mouseLocation),
              let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let inset: CGFloat = 10
        let minX = visible.minX + inset
        let maxX = visible.maxX - panel.frame.width - inset
        let minY = visible.minY + inset
        let maxY = visible.maxY - panel.frame.height - inset
        guard maxX > minX, maxY > minY else { return }

        let horizontal = CGFloat.random(in: 130...300) * (Bool.random() ? 1 : -1)
        let vertical = CGFloat.random(in: -52...52)
        let start = panel.frame.origin
        var destination = start
        destination.x = max(minX, min(maxX, destination.x + horizontal))
        destination.y = max(minY, min(maxY, destination.y + vertical))
        if abs(destination.x - panel.frame.minX) < 24 {
            destination.x = panel.frame.midX < visible.midX
                ? min(maxX, panel.frame.minX + 110)
                : max(minX, panel.frame.minX - 110)
        }
        petWalking = true
        defer { petWalking = false }
        for step in 1...36 {
            guard !Task.isCancelled, panel.isVisible, !AppState.shared.capsuleExpanded else { return }
            let raw = CGFloat(step) / 36
            let eased = raw < 0.5 ? 2 * raw * raw : 1 - pow(-2 * raw + 2, 2) / 2
            panel.setFrameOrigin(NSPoint(x: start.x + (destination.x - start.x) * eased,
                                         y: start.y + (destination.y - start.y) * eased))
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
        }
    }

    func showPetMenu(for event: NSEvent) {
        guard let view = panel?.contentView else { return }
        let menu = NSMenu(title: "LingoOS")
        let translate = NSMenuItem(title: TargetMonitor.shared.translateTitle,
                                   action: #selector(petTranslate), keyEquivalent: "")
        translate.target = self; menu.addItem(translate)
        let summary = NSMenuItem(title: "总结当前内容", action: #selector(petSummarize), keyEquivalent: "")
        summary.target = self; menu.addItem(summary)
        menu.addItem(.separator())
        let isPill = AppSettings.shared.capsuleStyle == .pill
        let switchStyle = NSMenuItem(
            title: isPill ? "切换为外星人宠物" : "切换为极简胶囊",
            action: #selector(toggleCapsuleStyle),
            keyEquivalent: ""
        )
        switchStyle.target = self; menu.addItem(switchStyle)
        if isPill {
            let switchEdge = NSMenuItem(
                title: AppSettings.shared.capsuleDockEdge == .trailing ? "吸附到屏幕左侧" : "吸附到屏幕右侧",
                action: #selector(toggleDockEdge),
                keyEquivalent: ""
            )
            switchEdge.target = self; menu.addItem(switchEdge)
        } else {
            let roam = NSMenuItem(title: "自动漫游", action: #selector(togglePetRoaming), keyEquivalent: "")
            roam.target = self; roam.state = AppSettings.shared.petRoaming ? .on : .off
            menu.addItem(roam)
        }
        let workspace = NSMenuItem(title: "打开工作台", action: #selector(openWorkspace), keyEquivalent: "")
        workspace.target = self; menu.addItem(workspace)
        let hide = NSMenuItem(title: isPill ? "隐藏胶囊" : "隐藏宠物", action: #selector(hidePet), keyEquivalent: "")
        hide.target = self; menu.addItem(hide)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func petTranslate() { LingoActions.contextualTranslation() }
    @objc private func petSummarize() { LingoActions.contextualSummary() }
    @objc private func toggleCapsuleStyle() {
        AppSettings.shared.capsuleStyle = AppSettings.shared.capsuleStyle == .pill ? .alien : .pill
    }
    @objc private func toggleDockEdge() {
        AppSettings.shared.capsuleDockEdge = AppSettings.shared.capsuleDockEdge == .trailing ? .leading : .trailing
    }
    @objc private func togglePetRoaming() { AppSettings.shared.petRoaming.toggle() }
    @objc private func openWorkspace() { MainWindowController.shared.show() }
    @objc private func hidePet() { AppSettings.shared.showCapsule = false }

    private func observeVisibility() {
        AppSettings.shared.$showCapsule
            .removeDuplicates()
            .sink { [weak self] _ in self?.sync() }
            .store(in: &cancellables)
        AppSettings.shared.$capsuleStyle
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] style in
                DispatchQueue.main.async {
                    if style == .pill {
                        self?.petWalking = false
                        self?.stopDeskPose()
                    }
                    self?.syncSize()
                }
            }
            .store(in: &cancellables)
        AppSettings.shared.$capsuleDockEdge
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self, !self.isSnappingDockEdge else { return }
                DispatchQueue.main.async { self.syncSize() }
            }
            .store(in: &cancellables)
    }

    // MARK: - Construction

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }

        let panel = LingoPetPanel(
            contentRect: NSRect(origin: .zero, size: Self.compactSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.registerForDraggedTypes([.fileURL])

        let hosting = NSHostingView(rootView: CapsuleView()
            .environmentObject(AppState.shared)
            .environmentObject(AppSettings.shared))
        hosting.frame = NSRect(origin: .zero, size: Self.compactSize)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        self.panel = panel
        updateAccessibilityLabel()
        return panel
    }

    /// First run: bottom-centre of the screen with the cursor. Afterwards the user's drag
    /// position is remembered.
    private func positionIfNeeded(_ panel: NSPanel) {
        let size = Self.targetSize
        if AppSettings.shared.capsuleStyle == .pill, !AppState.shared.capsuleExpanded {
            let savedPoint = UserDefaults.standard.string(forKey: Self.originKey).flatMap { NSPointFromString($0) as NSPoint? }
            let screen = savedPoint.flatMap { pt in NSScreen.screens.first(where: { $0.frame.contains(pt) }) }
                ?? NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
                ?? NSScreen.main
            guard let visible = screen?.visibleFrame else { return }
            let x = AppSettings.shared.capsuleDockEdge == .trailing ? visible.maxX - size.width : visible.minX
            let baseY = savedPoint?.y ?? (visible.midY - size.height / 2)
            let y = max(visible.minY + 12, min(baseY, visible.maxY - size.height - 12))
            panel.setFrameOrigin(NSPoint(x: x, y: y))
            return
        }
        if let saved = UserDefaults.standard.string(forKey: Self.originKey),
           let point = NSPointFromString(saved) as NSPoint?,
           let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            let visible = screen.visibleFrame
            let inset: CGFloat = 6
            panel.setFrameOrigin(NSPoint(
                x: max(visible.minX + inset, min(point.x, visible.maxX - size.width - inset)),
                y: max(visible.minY + inset, min(point.y, visible.maxY - size.height - inset))
            ))
            return
        }
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = NSPoint(x: visible.midX - size.width / 2,
                             y: visible.minY + 28)
        panel.setFrameOrigin(origin)
    }

    // MARK: - Drag & drop file translation

    func setFileDropTargeted(_ targeted: Bool) {
        if isFileDropTargeted != targeted {
            isFileDropTargeted = targeted
        }
    }

    func handleDroppedFiles(_ urls: [URL]) {
        guard let url = urls.first(where: { $0.isFileURL && !$0.hasDirectoryPath }) else { return }
        fileDropTask?.cancel()
        fileDropTask = Task { @MainActor in
            let token = QuickActionStatus.shared.begin("翻译文件", detail: "正在读取 \(url.lastPathComponent)…")
            let ext = url.pathExtension.lowercased()
            let settings = AppSettings.shared
            let target = settings.targetLanguage
            let source = settings.sourceLanguage
            let preferred = settings.providerID
            let fallback = settings.fallbackToApple
            let config = settings.providerConfig

            let translateTexts: ([String], Int) async throws -> [String] = { texts, chunkSize in
                guard !texts.isEmpty else { return [] }
                var out: [String] = []
                out.reserveCapacity(texts.count)
                var index = 0
                while index < texts.count {
                    try Task.checkCancellation()
                    let end = min(index + chunkSize, texts.count)
                    QuickActionStatus.shared.updateProgress(
                        token,
                        detail: "正在翻译 \(url.lastPathComponent) · \(index + 1)-\(end) / \(texts.count) 段"
                    )
                    let chunk = Array(texts[index..<end])
                    let res = try await TranslateRouter.translate(
                        texts: chunk,
                        source: source,
                        target: target,
                        preferred: preferred,
                        fallbackToApple: fallback,
                        config: config
                    )
                    out.append(contentsOf: res.texts)
                    index = end
                }
                return out
            }

            do {
                if ["docx", "xlsx", "pptx"].contains(ext) {
                    let written = try await OfficeRewriter.translatedCopy(
                        path: url.path,
                        ext: ext,
                        languageSuffix: target.code,
                        inPlace: false,
                        openResult: true
                    ) { texts in
                        try await translateTexts(texts, 16)
                    }
                    QuickActionStatus.shared.finish(
                        token,
                        result: "已生成译本：\(written.url.lastPathComponent)\n保存位置：\(written.url.deletingLastPathComponent().path)",
                        detail: "文件翻译完成 · \(written.url.lastPathComponent)",
                        reopenTitle: "在 Finder 中查看"
                    ) {
                        NSWorkspace.shared.activateFileViewerSelecting([written.url])
                    }
                    AppState.shared.capsuleExpanded = true
                    self.sync()
                } else if ext == "pdf" {
                    let exportedURL = try await PDFTranslationExporter.export(
                        path: url.path,
                        languageSuffix: target.code,
                        translate: { texts in
                            try await translateTexts(texts, 16)
                        },
                        progress: { completed, total in
                            QuickActionStatus.shared.updateProgress(token, detail: "正在翻译 PDF · \(completed) / \(total) 段")
                        }
                    )
                    NSWorkspace.shared.open(exportedURL)
                    QuickActionStatus.shared.finish(
                        token,
                        result: "已导出双语 PDF：\(exportedURL.lastPathComponent)\n保存位置：\(exportedURL.deletingLastPathComponent().path)",
                        detail: "PDF 翻译完成 · \(exportedURL.lastPathComponent)",
                        reopenTitle: "在 Finder 中查看"
                    ) {
                        NSWorkspace.shared.activateFileViewerSelecting([exportedURL])
                    }
                    AppState.shared.capsuleExpanded = true
                    self.sync()
                } else if Self.supportedDropImageExtensions.contains(ext) {
                    QuickActionStatus.shared.updateProgress(token, detail: "正在识别图片文字：\(url.lastPathComponent)…")
                    guard let image = OCRCapture.loadCGImage(at: url) else {
                        throw CaptureError.providerUnavailable("无法读取图片：\(url.lastPathComponent)")
                    }
                    let lines = try await OCRCapture.ocr(image)
                    let paragraphs = OCRCapture.mergeLines(lines, smartUnwrap: settings.ocrSmartUnwrap, minimumLength: 1)
                    guard !paragraphs.isEmpty else {
                        throw CaptureError.emptyContent("未在图片 \(url.lastPathComponent) 中识别到文字。")
                    }
                    let text = paragraphs.joined(separator: "\n\n")
                    QuickActionStatus.shared.finish(
                        token,
                        result: text,
                        detail: "已识别图片文字，正在弹出译文卡片"
                    )
                    let snapshot = SelectionSnapshot(
                        text: text,
                        appID: 0,
                        appName: url.lastPathComponent,
                        canWrite: false,
                        writeSession: nil,
                        bounds: nil,
                        targetDescription: "拖入图片 · \(url.lastPathComponent)"
                    )
                    SelectionCardController.shared.perform(snapshot: snapshot, action: .translate)
                } else if Self.supportedDropDocumentExtensions.contains(ext) {
                    let texts = try DocumentCapture.extractBlocks(path: url.path, ext: ext, maxBlocks: 10000)
                    guard !texts.isEmpty else {
                        throw CaptureError.emptyContent(url.lastPathComponent)
                    }
                    let translated = try await translateTexts(texts, 20)
                    let bilingual = zip(texts, translated).map { $0 + "\n" + $1 }.joined(separator: "\n\n")
                    let outURL = url.deletingPathExtension().appendingPathExtension("\(target.code)-\(UUID().uuidString.prefix(6)).txt")
                    try bilingual.write(to: outURL, atomically: true, encoding: .utf8)
                    NSWorkspace.shared.open(outURL)
                    let preview = String(translated.joined(separator: "\n\n").prefix(1200))
                    QuickActionStatus.shared.finish(
                        token,
                        result: "已生成双语译本：\(outURL.lastPathComponent)\n\n\(preview)",
                        detail: "文件翻译完成 · \(outURL.lastPathComponent)",
                        reopenTitle: "在 Finder 中查看"
                    ) {
                        NSWorkspace.shared.activateFileViewerSelecting([outURL])
                    }
                    AppState.shared.capsuleExpanded = true
                    self.sync()
                } else {
                    QuickActionStatus.shared.fail(
                        token,
                        message: "暂不支持「.\(ext)」格式，支持拖入 DOCX、XLSX、PPTX、PDF、TXT/MD/RTF 或常见图片文件进行翻译。"
                    )
                    AppState.shared.capsuleExpanded = true
                    self.sync()
                }
            } catch is CancellationError {
                QuickActionStatus.shared.cancel(token)
            } catch {
                QuickActionStatus.shared.fail(token, message: error.localizedDescription)
                AppState.shared.capsuleExpanded = true
                self.sync()
            }
        }
    }

    // MARK: - NSWindowDelegate

    nonisolated func windowDidMove(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let panel = self.panel else { return }
            UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: Self.originKey)
        }
    }
}

/// Consumes secondary clicks before AppKit can forward them to the desktop or the app below
/// the transparent pet panel, and accepts file drops for direct translation.
@MainActor
private final class LingoPetPanel: NSPanel {
    private func extractFileURLs(from info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let objects = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        return objects.filter { $0.isFileURL && !$0.hasDirectoryPath }
    }

    @objc(draggingEntered:)
    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = extractFileURLs(from: sender)
        guard !urls.isEmpty else { return [] }
        CapsuleController.shared.setFileDropTargeted(true)
        return .copy
    }

    @objc(draggingUpdated:)
    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        extractFileURLs(from: sender).isEmpty ? [] : .copy
    }

    @objc(draggingExited:)
    func draggingExited(_ sender: NSDraggingInfo?) {
        CapsuleController.shared.setFileDropTargeted(false)
    }

    @objc(draggingEnded:)
    func draggingEnded(_ sender: NSDraggingInfo) {
        CapsuleController.shared.setFileDropTargeted(false)
    }

    @objc(performDragOperation:)
    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        CapsuleController.shared.setFileDropTargeted(false)
        let urls = extractFileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        CapsuleController.shared.handleDroppedFiles(urls)
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if !AppState.shared.capsuleExpanded {
            if AppSettings.shared.capsuleStyle == .pill,
               event.type == .leftMouseDown,
               let zone = pillZone(at: event.locationInWindow) {
                trackPillInteraction(from: event, zone: zone)
                return
            }
            if AppSettings.shared.capsuleStyle == .alien,
               event.type == .leftMouseDown, petBodyContains(event.locationInWindow) {
                trackPetDrag(from: event)
                return
            }
            if event.type == .rightMouseDown {
                CapsuleController.shared.showPetMenu(for: event)
                return
            }
            if event.type == .rightMouseUp { return }
        }
        super.sendEvent(event)
    }

    private func pillZone(at windowPoint: NSPoint) -> EdgeDockZone? {
        let dockEdge = AppSettings.shared.capsuleDockEdge
        let tabMinX = dockEdge == .trailing ? CapsuleController.pillShadowGutter : 0
        let localPoint = CGPoint(
            x: windowPoint.x - tabMinX,
            y: CapsuleController.pillSize.height - windowPoint.y
        )
        let zone = CapsuleController.pillZone(localPoint: localPoint, dockEdge: dockEdge)
        return zone == .none ? nil : zone
    }

    private func trackPillInteraction(from down: NSEvent, zone: EdgeDockZone) {
        let startMouse = NSEvent.mouseLocation
        let startOrigin = frame.origin
        var moved = false
        var detached = false
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]

        while let event = NSApp.nextEvent(
            matching: mask,
            until: .distantFuture,
            inMode: .eventTracking,
            dequeue: true
        ) {
            if event.type == .leftMouseUp { break }
            let mouse = NSEvent.mouseLocation
            let dx = mouse.x - startMouse.x
            let dy = mouse.y - startMouse.y
            if !moved, hypot(dx, dy) > 3 {
                moved = true
                NSCursor.closedHand.set()
            }
            guard moved else { continue }
            if !detached, abs(dx) >= 56 {
                detached = true
            }
            var origin = NSPoint(x: detached ? startOrigin.x + dx : startOrigin.x, y: startOrigin.y + dy)
            let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? screen
                ?? NSScreen.main
            if let visible = activeScreen?.visibleFrame {
                origin.y = max(visible.minY + 12, min(origin.y, visible.maxY - frame.height - 12))
            }
            setFrameOrigin(origin)
        }

        NSCursor.arrow.set()
        if moved {
            CapsuleController.shared.snapPillToScreenEdge(animated: true)
            return
        }
        switch zone {
        case .translate:
            LingoActions.contextualTranslation()
        case .expand:
            CapsuleController.shared.expandFromPet()
        case .body, .none:
            break
        }
    }

    /// Own the mouse until button-up. Without an event-tracking loop, a borderless transparent
    /// panel loses dragged events as soon as the pointer leaves the small pet body.
    private func trackPetDrag(from down: NSEvent) {
        let startMouse = NSEvent.mouseLocation
        let startOrigin = frame.origin
        var moved = false
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]

        while let event = NSApp.nextEvent(matching: mask, until: .distantFuture,
                                          inMode: .eventTracking, dequeue: true) {
            if event.type == .leftMouseUp { break }
            let mouse = NSEvent.mouseLocation
            let dx = mouse.x - startMouse.x
            let dy = mouse.y - startMouse.y
            if hypot(dx, dy) > 2 { moved = true }
            guard moved else { continue }
            var origin = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
            if let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                origin.x = max(visible.minX, min(origin.x, visible.maxX - frame.width))
                origin.y = max(visible.minY, min(origin.y, visible.maxY - frame.height))
            }
            setFrameOrigin(origin)
        }

        if moved {
            CapsuleController.shared.petWasDragged()
        } else if down.clickCount >= 2 {
            CapsuleController.shared.expandFromPet()
        } else {
            CapsuleController.shared.petWasClicked()
        }
    }

    /// AppKit coordinates have their origin at the lower-left. The pet occupies the left
    /// 96 points; the independent speech bubble begins to its right.
    private func petBodyContains(_ point: NSPoint) -> Bool {
        NSRect(x: 0, y: 0, width: 96, height: 108).contains(point)
    }
}
