import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// Interactive Screenshot Studio: freezes all displays, lets the user drag/resize a selection
/// with live dimensions, annotate (shapes, arrows, pen, text, highlighter, mosaic, blur, numbers),
/// pin to desktop, translate, extract OCR text, scan QR codes, ask AI, save PNG, or copy.
@MainActor
final class RegionOCRController: NSObject, NSWindowDelegate {

    static let shared = RegionOCRController()

    enum Mode: Sendable {
        case translate
        case extractOnly
    }

    private var captureWindow: NSWindow?
    private var canvasView: ScreenshotCanvasView?
    private var studioCancellables = Set<AnyCancellable>()
    private var launchTask: Task<Void, Never>?
    private var statusToken: UUID?
    private var ocrTask: Task<Void, Never>?
    private var retranslateTask: Task<Void, Never>?
    private var resultPanel: NSPanel?
    private var activeResultModel: RegionResultModel?
    private var currentMode: Mode = .translate
    private var monitor: Any?
    private var userMovedToolbar = false

    let studioState = ScreenshotStudioState()

    func start(mode: Mode = .translate) {
        guard captureWindow == nil, launchTask == nil else { return }
        ocrTask?.cancel()
        retranslateTask?.cancel()
        currentMode = mode
        let title = mode == .extractOnly ? "截图提字" : "截图翻译"
        let id = QuickActionStatus.shared.begin(title, detail: "拖拽框选区域 · 支持标注、贴图、翻译与二维码识别 · Esc 取消")
        statusToken = id
        guard Permissions.screenRecordingGranted else {
            QuickActionStatus.shared.fail(id, message: "需要屏幕录制权限，请授权后重新截图。")
            Permissions.requestScreenRecording()
            return
        }

        CapsuleController.shared.suspendedForCapture = true
        CapsuleController.shared.sync()
        resultPanel?.orderOut(nil)

        launchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 55_000_000)
            let backdrops = await ScreenBackdrop.captureAllScreens()
            guard let self else { return }
            self.launchTask = nil
            guard self.statusToken == id, !Task.isCancelled else {
                CapsuleController.shared.suspendedForCapture = false
                CapsuleController.shared.sync()
                return
            }
            guard !backdrops.isEmpty else {
                CapsuleController.shared.suspendedForCapture = false
                CapsuleController.shared.sync()
                QuickActionStatus.shared.fail(id, message: "屏幕截图失败，请检查「屏幕录制」权限后重试。")
                return
            }
            self.presentStudio(backdrops: backdrops, token: id)
        }
    }

    private func presentStudio(backdrops: [ScreenBackdrop], token: UUID) {
        studioState.resetForNewSession()
        userMovedToolbar = false

        let screenBounds = NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let window = ScreenshotOverlayWindow(
            contentRect: screenBounds,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.level = .screenSaver
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = false
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hasShadow = false
        window.isReleasedWhenClosed = false

        let canvas = ScreenshotCanvasView(
            frame: CGRect(origin: .zero, size: screenBounds.size),
            backdrops: backdrops,
            overlayOrigin: screenBounds.origin,
            studioState: studioState
        )
        let toolbarView = makeToolbarHostingView()
        canvas.attachToolbar(toolbarView)
        canvas.onSelectionChanged = { [weak self] localRect, isDragging in
            self?.handleSelectionChanged(localRect, isDragging: isDragging)
        }
        canvas.onQuickConfirm = { [weak self] in
            self?.confirmAndCopy()
        }

        window.contentView = canvas
        self.canvasView = canvas
        self.captureWindow = window
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
        NSApp.activate(ignoringOtherApps: true)

        observeStudioChanges()

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyEvent(event)
        }
    }

    private func makeToolbarHostingView() -> NSHostingView<ScreenshotToolbarView> {
        let actions = ScreenshotToolbarActions(
            onDragBy: { [weak self] delta in
                self?.userMovedToolbar = true
                self?.canvasView?.moveToolbar(by: delta)
            },
            onPin: { [weak self] in self?.pinSelectionToScreen() },
            onTranslate: { [weak self] lang in self?.translateSelection(targetLanguage: lang) },
            onExtractText: { [weak self] in self?.extractTextFromSelection() },
            onScanQR: { [weak self] in self?.scanQRFromSelection() },
            onAskAI: { [weak self] in self?.askAISelection() },
            onUndo: { [weak self] in
                self?.studioState.undo()
                self?.canvasView?.invalidateRenderCacheAndRedraw()
            },
            onSave: { [weak self] in self?.saveSelectionAsPNG() },
            onCancel: { [weak self] in self?.cancel() },
            onConfirm: { [weak self] in self?.confirmAndCopy() },
            onToolChanged: { [weak self] in
                self?.canvasView?.commitActiveTextEditorIfNeeded()
                self?.canvasView?.needsDisplay = true
            }
        )
        return NSHostingView(rootView: ScreenshotToolbarView(state: studioState, actions: actions))
    }

    private func observeStudioChanges() {
        studioCancellables.removeAll()
        studioState.$activeTool
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.relayoutToolbarHeightPreservingTop()
            }
            .store(in: &studioCancellables)
        studioState.$toastMessage
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.relayoutToolbarHeightPreservingTop()
            }
            .store(in: &studioCancellables)
    }

    private func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
        if canvasView?.hasActiveTextEditor == true {
            return event
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53 { // Esc
            cancel()
            return nil
        }
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Keypad Enter
            if hasValidSelection {
                confirmAndCopy()
                return nil
            }
        }
        if flags == .command {
            let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if ch == "z" {
                studioState.undo()
                canvasView?.invalidateRenderCacheAndRedraw()
                return nil
            }
            if ch == "c", hasValidSelection {
                confirmAndCopy()
                return nil
            }
            if ch == "s", hasValidSelection {
                saveSelectionAsPNG()
                return nil
            }
        }
        if flags == [.command, .shift], (event.charactersIgnoringModifiers?.lowercased() ?? "") == "z" {
            studioState.redo()
            canvasView?.invalidateRenderCacheAndRedraw()
            return nil
        }
        return event
    }

    private var hasValidSelection: Bool {
        guard let rect = canvasView?.selectionRect else { return false }
        return rect.width >= 16 && rect.height >= 16
    }

    private func globalSelectionRect() -> CGRect {
        guard let canvas = canvasView else { return .zero }
        return canvas.selectionRect.offsetBy(dx: canvas.overlayOrigin.x, dy: canvas.overlayOrigin.y)
    }

    private func handleSelectionChanged(_ localRect: CGRect, isDragging: Bool) {
        guard let canvas = canvasView else { return }
        if isDragging || localRect.width < 16 || localRect.height < 16 {
            canvas.hideToolbar()
            return
        }
        canvas.positionToolbar(
            in: visibleScreenLocalFrame(for: canvas),
            preservingTop: false,
            userMoved: userMovedToolbar
        )
    }

    private func visibleScreenLocalFrame(for canvas: ScreenshotCanvasView) -> CGRect {
        let globalRect = globalSelectionRect()
        let center = NSPoint(x: globalRect.midX, y: globalRect.midY)
        let visibleGlobal = NSScreen.screens.first(where: { NSMouseInRect(center, $0.frame, false) })?.visibleFrame
            ?? NSScreen.screens.first(where: { $0.frame.intersects(globalRect) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(origin: canvas.overlayOrigin, size: canvas.bounds.size)
        return visibleGlobal.offsetBy(dx: -canvas.overlayOrigin.x, dy: -canvas.overlayOrigin.y)
    }

    private func relayoutToolbarHeightPreservingTop() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let canvas = self.canvasView, self.hasValidSelection else { return }
            canvas.positionToolbar(
                in: self.visibleScreenLocalFrame(for: canvas),
                preservingTop: true,
                userMoved: self.userMovedToolbar
            )
        }
    }

    // MARK: - Render & Dismiss Helpers

    private func renderSelectionImage(includeAnnotations: Bool) -> CGImage? {
        guard let canvas = canvasView,
              canvas.selectionRect.width >= 2,
              canvas.selectionRect.height >= 2 else { return nil }
        canvas.commitActiveTextEditorIfNeeded()
        if includeAnnotations {
            return ScreenshotRenderer.renderFinalImage(
                backdrops: canvas.backdrops,
                overlayOrigin: canvas.overlayOrigin,
                selectionRect: canvas.selectionRect,
                annotations: studioState.annotations,
                scale: canvas.backdropScale
            )
        }
        return ScreenshotRenderer.compositeBaseImage(
            backdrops: canvas.backdrops,
            overlayOrigin: canvas.overlayOrigin,
            selectionRect: canvas.selectionRect,
            scale: canvas.backdropScale
        )
    }

    private func dismissStudio(restoreCapsule: Bool, collapseExpandedCapsule: Bool) {
        launchTask?.cancel()
        launchTask = nil
        studioCancellables.removeAll()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        canvasView?.commitActiveTextEditorIfNeeded()
        canvasView = nil
        captureWindow?.orderOut(nil)
        captureWindow = nil

        if restoreCapsule {
            if collapseExpandedCapsule && AppState.shared.capsuleExpanded {
                AppState.shared.capsuleExpanded = false
                CapsuleController.shared.syncSize()
            }
            CapsuleController.shared.suspendedForCapture = false
            CapsuleController.shared.sync()
        }
    }

    func cancel(restoreCapsule: Bool = true) {
        if restoreCapsule {
            QuickActionStatus.shared.cancel(statusToken)
        }
        dismissStudio(restoreCapsule: restoreCapsule, collapseExpandedCapsule: false)
    }

    // MARK: - Studio Actions

    private func confirmAndCopy() {
        let globalRect = globalSelectionRect()
        guard let image = renderSelectionImage(includeAnnotations: true) else {
            cancel()
            return
        }
        ScreenshotRenderer.copyToPasteboard(image)
        let w = Int(globalRect.width.rounded())
        let h = Int(globalRect.height.rounded())
        if let token = statusToken {
            QuickActionStatus.shared.finish(
                token,
                result: "已复制截图（\(w) × \(h)）到剪贴板。",
                detail: "截图已复制 · 可直接 ⌘V 粘贴"
            )
        }
        dismissStudio(restoreCapsule: true, collapseExpandedCapsule: false)
    }

    private func pinSelectionToScreen() {
        let globalRect = globalSelectionRect()
        guard let image = renderSelectionImage(includeAnnotations: true) else {
            cancel()
            return
        }
        if let token = statusToken {
            QuickActionStatus.shared.finish(
                token,
                result: "已将截图贴图固定到屏幕。",
                detail: "滚轮缩放 · 双击关闭 · 右键更多操作"
            )
        }
        dismissStudio(restoreCapsule: true, collapseExpandedCapsule: true)
        PinnedScreenshotController.shared.pin(cgImage: image, at: globalRect)
    }

    private func translateSelection(targetLanguage: TargetLanguage?) {
        if let targetLanguage {
            AppSettings.shared.targetLanguageCode = targetLanguage.code
        }
        let globalRect = globalSelectionRect()
        // Use clean base image for maximum OCR fidelity when translating.
        guard let image = renderSelectionImage(includeAnnotations: false) else {
            cancel()
            return
        }
        dismissStudio(restoreCapsule: true, collapseExpandedCapsule: true)
        runOCROnImage(image, at: globalRect, mode: .translate)
    }

    private func extractTextFromSelection() {
        let globalRect = globalSelectionRect()
        guard let image = renderSelectionImage(includeAnnotations: false) else {
            cancel()
            return
        }
        dismissStudio(restoreCapsule: true, collapseExpandedCapsule: true)
        runOCROnImage(image, at: globalRect, mode: .extractOnly)
    }

    private func scanQRFromSelection() {
        let globalRect = globalSelectionRect()
        guard let image = renderSelectionImage(includeAnnotations: false) else {
            studioState.showToast("请先框选需要扫描的区域")
            return
        }
        Task { @MainActor [weak self] in
            let payloads = await ScreenshotQRScanner.scan(image)
            guard let self else { return }
            if payloads.isEmpty {
                self.studioState.showToast("未在选区内检测到二维码或条形码")
                return
            }
            let joined = payloads.joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(joined, forType: .string)
            if let token = self.statusToken {
                QuickActionStatus.shared.finish(
                    token,
                    result: joined,
                    detail: "已识别 \(payloads.count) 个码并复制到剪贴板"
                ) { [weak self] in
                    self?.resultPanel?.orderFrontRegardless()
                }
            }
            self.dismissStudio(restoreCapsule: true, collapseExpandedCapsule: true)
            self.showQRResult(payloads: payloads, at: globalRect)
        }
    }

    private func askAISelection() {
        guard let image = renderSelectionImage(includeAnnotations: true) else {
            cancel()
            return
        }
        dismissStudio(restoreCapsule: true, collapseExpandedCapsule: true)
        sendImageToAI(image)
    }

    private func saveSelectionAsPNG() {
        guard let image = renderSelectionImage(includeAnnotations: true) else {
            cancel()
            return
        }
        dismissStudio(restoreCapsule: true, collapseExpandedCapsule: false)
        savePNG(image)
    }

    // MARK: - Reusable Image Entry Points (also used by PinnedScreenshotController)

    func runOCROnImage(_ cgImage: CGImage, at rect: CGRect, mode: Mode) {
        ocrTask?.cancel()
        currentMode = mode
        let token = QuickActionStatus.shared.begin(
            mode == .extractOnly ? "截图提字" : "截图翻译",
            detail: "正在识别选区文字…"
        )
        statusToken = token
        ocrTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let settings = AppSettings.shared
            do {
                let rawLines = try await OCRCapture.ocr(cgImage)
                guard self.statusToken == token, !Task.isCancelled else { return }
                let smartUnwrap = settings.ocrSmartUnwrap
                let sourceLines = OCRCapture.mergeLines(rawLines, smartUnwrap: smartUnwrap, minimumLength: 1)
                guard !sourceLines.isEmpty else {
                    throw CaptureError.providerUnavailable("选区内没有识别到文字，请重新框选。")
                }

                if mode == .extractOnly {
                    let joined = sourceLines.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(joined, forType: .string)
                    let model = RegionResultModel(
                        mode: .extractOnly,
                        rawLines: rawLines,
                        sourceLines: sourceLines,
                        translatedLines: [],
                        smartUnwrap: smartUnwrap,
                        displayTab: .original
                    )
                    self.showResult(model: model, at: rect)
                    QuickActionStatus.shared.finish(token, result: joined, detail: "已提取文字并复制到剪贴板") { [weak self] in
                        self?.resultPanel?.orderFrontRegardless()
                    }
                    return
                }

                let result = try await TranslateRouter.translate(
                    texts: sourceLines,
                    source: settings.sourceLanguage,
                    target: settings.targetLanguage,
                    preferred: settings.providerID,
                    fallbackToApple: settings.fallbackToApple,
                    config: settings.providerConfig
                )
                guard self.statusToken == token, !Task.isCancelled else { return }
                let model = RegionResultModel(
                    mode: .translate,
                    rawLines: rawLines,
                    sourceLines: sourceLines,
                    translatedLines: result.texts,
                    smartUnwrap: smartUnwrap,
                    displayTab: .translated
                )
                self.showResult(model: model, at: rect)
                QuickActionStatus.shared.finish(token, result: result.texts.joined(separator: "\n")) { [weak self] in
                    self?.resultPanel?.orderFrontRegardless()
                }
            } catch {
                guard self.statusToken == token, !Task.isCancelled else { return }
                QuickActionStatus.shared.fail(token, message: error.localizedDescription)
                self.showResult(lines: ["识别/翻译失败：\(error.localizedDescription)"], at: rect)
            }
        }
    }

    func scanQR(in cgImage: CGImage, at rect: CGRect) {
        Task { @MainActor [weak self] in
            let payloads = await ScreenshotQRScanner.scan(cgImage)
            guard let self else { return }
            if payloads.isEmpty {
                self.showResult(lines: ["未在图片中检测到二维码或条形码。"], at: rect)
                return
            }
            let joined = payloads.joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(joined, forType: .string)
            self.showQRResult(payloads: payloads, at: rect)
        }
    }

    func sendImageToAI(_ cgImage: CGImage) {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let image = NSImage(size: NSSize(width: cgImage.width, height: cgImage.height))
        image.addRepresentation(rep)
        do {
            let attachment = try ExplanationAttachment.image(image, displayName: "屏幕截图.jpg")
            let ai = AIAssistantModel.shared
            if ai.pendingAttachments.count >= 4 {
                ai.pendingAttachments.removeFirst()
            }
            ai.pendingAttachments.append(attachment)
            MainWindowController.shared.show(pane: .ai)
        } catch {
            showResult(lines: ["添加到 AI 助手失败：\(error.localizedDescription)"], at: CGRect(x: 300, y: 300, width: 360, height: 180))
        }
    }

    func savePNG(_ cgImage: CGImage) {
        guard let data = ScreenshotRenderer.pngData(from: cgImage) else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "LingoOS-截图-\(formatter.string(from: Date())).png"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                if let token = statusToken {
                    QuickActionStatus.shared.finish(token, result: url.path, detail: "已保存截图到 \(url.lastPathComponent)")
                }
            } catch {
                Log.error("Failed to save screenshot PNG: \(error.localizedDescription)")
            }
        }
    }

    private func showQRResult(payloads: [String], at rect: CGRect) {
        activeResultModel = nil
        let panel = resultPanel ?? makeResultPanel()
        (panel.contentViewController as? NSHostingController<AnyView>)?.rootView =
            AnyView(ScreenshotQRResultView(
                payloads: payloads,
                onTranslate: { [weak self] text in
                    self?.translateQRText(text, at: rect)
                },
                onClose: { [weak self] in
                    self?.resultPanel?.orderOut(nil)
                }
            ))
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let visible = NSScreen.screens.first(where: { $0.frame.contains(center) })?.visibleFrame
            ?? NSScreen.screens.first(where: { $0.frame.intersects(rect) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame ?? rect
        var frame = Self.resultFrame(lines: payloads, region: rect, visible: visible)
        frame.size.height = min(max(frame.height, 200), visible.height)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        resultPanel = panel
    }

    private func translateQRText(_ text: String, at rect: CGRect) {
        let model = RegionResultModel(
            mode: .translate,
            rawLines: [],
            sourceLines: [text],
            translatedLines: [],
            smartUnwrap: false,
            displayTab: .translated
        )
        showResult(model: model, at: rect)
        retranslate(model: model)
    }

    func toggleSmartUnwrap(for model: RegionResultModel) {
        guard activeResultModel === model else { return }
        AppSettings.shared.ocrSmartUnwrap = model.smartUnwrap
        let newSource = OCRCapture.mergeLines(model.rawLines, smartUnwrap: model.smartUnwrap, minimumLength: 1)
        model.sourceLines = newSource
        if model.mode == .extractOnly {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(newSource.joined(separator: "\n"), forType: .string)
        } else {
            retranslate(model: model)
        }
    }

    func translateExtracted(_ model: RegionResultModel) {
        guard activeResultModel === model else { return }
        model.mode = .translate
        model.displayTab = .translated
        retranslate(model: model)
    }

    private func retranslate(model: RegionResultModel) {
        retranslateTask?.cancel()
        guard !model.sourceLines.isEmpty else { return }
        model.translating = true
        model.error = nil
        let settings = AppSettings.shared
        let source = model.sourceLines
        let sourceLang = settings.sourceLanguage
        let targetLang = settings.targetLanguage
        let preferred = settings.providerID
        let fallback = settings.fallbackToApple
        let config = settings.providerConfig
        retranslateTask = Task { [weak self, weak model] in
            do {
                let result = try await TranslateRouter.translate(
                    texts: source,
                    source: sourceLang,
                    target: targetLang,
                    preferred: preferred,
                    fallbackToApple: fallback,
                    config: config
                )
                guard let self, let model, !Task.isCancelled, self.activeResultModel === model else { return }
                model.translatedLines = result.texts
                model.translating = false
            } catch {
                guard let self, let model, !Task.isCancelled, self.activeResultModel === model else { return }
                model.error = error.localizedDescription
                model.translating = false
            }
        }
    }

    private func showResult(model: RegionResultModel, at rect: CGRect) {
        activeResultModel = model
        let panel = resultPanel ?? makeResultPanel()
        (panel.contentViewController as? NSHostingController<AnyView>)?.rootView =
            AnyView(RegionOCRResultPanelView(model: model) { [weak self] in
                self?.retranslateTask?.cancel()
                self?.activeResultModel = nil
                self?.resultPanel?.orderOut(nil)
            })
        let sizingLines = model.mode == .extractOnly ? model.sourceLines : model.translatedLines
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let visible = NSScreen.screens.first(where: { $0.frame.contains(center) })?.visibleFrame
            ?? NSScreen.screens.first(where: { $0.frame.intersects(rect) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame ?? rect
        var frame = Self.resultFrame(lines: sizingLines, region: rect, visible: visible)
        frame.size.height = min(max(frame.height, 220), visible.height)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        resultPanel = panel
    }

    private func showResult(lines: [String], at rect: CGRect) {
        activeResultModel = nil
        let panel = resultPanel ?? makeResultPanel()
        (panel.contentViewController as? NSHostingController<AnyView>)?.rootView =
            AnyView(RegionResultView(lines: lines) { [weak self] in self?.resultPanel?.orderOut(nil) })
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let visible = NSScreen.screens.first(where: { $0.frame.contains(center) })?.visibleFrame
            ?? NSScreen.screens.first(where: { $0.frame.intersects(rect) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame ?? rect
        let frame = Self.resultFrame(lines: lines, region: rect, visible: visible)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        resultPanel = panel
    }

    /// OCR blocks are paragraphs, not rendered lines: measure wrapping before sizing the panel.
    static func resultFrame(lines: [String], region: CGRect, visible: CGRect) -> CGRect {
        let width = min(max(region.width, 360), min(600, visible.width))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium), .paragraphStyle: paragraph
        ]
        let textHeight = lines.reduce(CGFloat(0)) { height, line in
            height + ceil((line as NSString).boundingRect(
                with: NSSize(width: max(1, width - 32), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes).height)
        } + CGFloat(max(0, lines.count - 1)) * 10
        let height = min(max(180, textHeight + 124), min(520, visible.height))
        return CGRect(x: min(max(region.minX, visible.minX), visible.maxX - width),
                      y: min(max(region.maxY - height, visible.minY), visible.maxY - height),
                      width: width, height: height)
    }

    private func makeResultPanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 120),
                            styleMask: [.borderless, .nonactivatingPanel, .resizable],
                            backing: .buffered, defer: false)
        panel.title = "LingoOS 截图翻译"
        panel.minSize = NSSize(width: 360, height: 180)
        panel.isMovableByWindowBackground = false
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
        return panel
    }
}

@MainActor
final class RegionResultModel: ObservableObject {
    enum DisplayTab: String, CaseIterable, Identifiable {
        case translated = "译文"
        case bilingual = "双语"
        case original = "原文"
        var id: String { rawValue }
    }

    @Published var mode: RegionOCRController.Mode
    let rawLines: [OCRCapture.OCRLine]
    @Published var sourceLines: [String]
    @Published var translatedLines: [String]
    @Published var smartUnwrap: Bool
    @Published var displayTab: DisplayTab
    @Published var isPinned = false
    @Published var translating = false
    @Published var error: String?

    init(mode: RegionOCRController.Mode,
         rawLines: [OCRCapture.OCRLine],
         sourceLines: [String],
         translatedLines: [String],
         smartUnwrap: Bool,
         displayTab: DisplayTab) {
        self.mode = mode
        self.rawLines = rawLines
        self.sourceLines = sourceLines
        self.translatedLines = translatedLines
        self.smartUnwrap = smartUnwrap
        self.displayTab = displayTab
    }

    var copyPayload: String {
        switch (mode, displayTab) {
        case (.extractOnly, _), (_, .original):
            return sourceLines.joined(separator: "\n")
        case (_, .translated):
            return translatedLines.joined(separator: "\n")
        case (_, .bilingual):
            return zip(sourceLines, translatedLines)
                .map { "\($0.0)\n\($0.1)" }
                .joined(separator: "\n\n")
        }
    }
}

private final class ScreenshotOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private struct ScreenshotQRResultView: View {
    let payloads: [String]
    let onTranslate: (String) -> Void
    let onClose: () -> Void
    @State private var isPinned = false

    private var primaryURL: URL? {
        for raw in payloads {
            if let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                return url
            }
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                FloatingPanelDragArea(
                    title: "识别二维码（已复制）",
                    icon: "qrcode.viewfinder",
                    onDrag: { isPinned = true }
                )
                Button { isPinned.toggle() } label: {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(MacIconButtonStyle(active: isPinned))
                .help(isPinned ? "已固定" : "固定结果浮层")
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(MacIconButtonStyle())
                .help("关闭结果浮层")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(payloads.enumerated()), id: \.offset) { index, payload in
                        Text(payload)
                            .font(.body.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if index + 1 < payloads.count {
                            Divider()
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack(spacing: 8) {
                if let url = primaryURL {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label("打开链接", systemImage: "safari")
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button("翻译内容") {
                    onTranslate(payloads.joined(separator: "\n"))
                }
                .buttonStyle(.bordered)
                .disabled(payloads.isEmpty)

                Spacer()

                CopyActionButton(title: "复制", style: .bordered, font: .callout) {
                    payloads.joined(separator: "\n")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .floatingPanelShell(cornerRadius: 14)
    }
}

/// A draggable header and fixed copy action surround the scrolling OCR translation.
struct RegionResultView: View {
    let lines: [String]
    var title = "截图翻译"
    var icon = "text.viewfinder"
    var copyTitle = "复制译文"
    let onClose: () -> Void
    @State private var isPinned = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                FloatingPanelDragArea(title: title, icon: icon, onDrag: { isPinned = true })
                Button { isPinned.toggle() } label: {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(MacIconButtonStyle(active: isPinned))
                .help(isPinned ? "已固定" : "固定浮层")
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(MacIconButtonStyle())
                .help("关闭结果浮层")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.body.weight(.medium))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                Spacer()
                CopyActionButton(title: copyTitle, style: .bordered, font: .callout) {
                    lines.joined(separator: "\n")
                }
                .disabled(lines.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .floatingPanelShell(cornerRadius: 14)
    }
}

struct RegionOCRResultPanelView: View {
    @ObservedObject var model: RegionResultModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                FloatingPanelDragArea(
                    title: model.mode == .extractOnly ? "截图提字（已复制）" : "截图翻译",
                    icon: model.mode == .extractOnly ? "doc.viewfinder" : "text.viewfinder",
                    onDrag: { model.isPinned = true }
                )
                if model.mode == .translate {
                    Picker("显示", selection: $model.displayTab) {
                        ForEach(RegionResultModel.DisplayTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 144)
                }
                Button { model.isPinned.toggle() } label: {
                    Image(systemName: model.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(MacIconButtonStyle(active: model.isPinned))
                .help(model.isPinned ? "已固定浮层" : "固定结果浮层")
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(MacIconButtonStyle())
                .help("关闭结果浮层")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.translating {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("正在重新翻译…").font(.callout).foregroundStyle(.secondary)
                        }
                    } else if let error = model.error {
                        Text(error).font(.callout).foregroundStyle(.orange)
                    }

                    if model.mode == .extractOnly || model.displayTab == .original {
                        ForEach(Array(model.sourceLines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.body.weight(.medium))
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if model.displayTab == .translated {
                        ForEach(Array(model.translatedLines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.body.weight(.medium))
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ForEach(0..<max(model.sourceLines.count, model.translatedLines.count), id: \.self) { index in
                            VStack(alignment: .leading, spacing: 4) {
                                if index < model.sourceLines.count {
                                    Text(model.sourceLines[index])
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
                                }
                                if index < model.translatedLines.count {
                                    Text(model.translatedLines[index])
                                        .font(.body.weight(.medium))
                                        .lineSpacing(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if index + 1 < max(model.sourceLines.count, model.translatedLines.count) {
                                Divider()
                            }
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack(spacing: 8) {
                Toggle("智能合并断行", isOn: $model.smartUnwrap)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .onChange(of: model.smartUnwrap) { _, _ in
                        RegionOCRController.shared.toggleSmartUnwrap(for: model)
                    }

                Spacer()

                if model.mode == .extractOnly {
                    Button("翻译文字") {
                        RegionOCRController.shared.translateExtracted(model)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.sourceLines.isEmpty)
                }

                CopyActionButton(
                    title: model.mode == .extractOnly ? "复制全文" : "复制",
                    style: .bordered,
                    font: .callout
                ) {
                    model.copyPayload
                }
                .disabled(model.copyPayload.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .floatingPanelShell(cornerRadius: 14)
    }
}
