import AppKit
import SwiftUI
import Combine

/// A document reading session: prepare the viewport once; pointer movement only reads memory.
@MainActor final class OfficeReadingController: ObservableObject {
    static let shared = OfficeReadingController()
    enum Mode: String, CaseIterable { case original = "查看原文", hover = "悬停看译文", page = "当前页翻译" }
    enum Phase { case idle, reading, translating, ready, failed, waiting }
    @Published private(set) var isRunning = false
    @Published private(set) var mode: Mode = .hover
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var status = "准备当前可见页，悬停直接查看译文"
    @Published private(set) var documentTitle = ""
    @Published var targetLanguageCode = AppSettings.shared.targetLanguageCode
    @Published var autoUpdate = true
    @Published private(set) var selection: SelectionSnapshot?
    @Published private(set) var result: SelectionCardModel?
    @Published private(set) var selectionStatus = ""
    @Published private(set) var selectionLoading = false
    private var selectionTask: Task<Void, Never>?
    private var selectionTicket = UUID()
    private var resultObserver: AnyCancellable?
    var hasSelection: Bool { selection != nil }
    var isVisible: Bool { bar?.isVisible == true }
    var selectionActionBusy: Bool { selectionLoading || result?.state == .loading || result?.writing == true }
    func contains(_ point: CGPoint) -> Bool { bar?.isVisible == true && bar?.frame.contains(point) == true }
    let page = OfficeReadingPage()
    private var document: OfficeDocumentIdentity?
    private var timer: Timer?
    private var monitor: Any?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var dirty = false
    private var lastChanged = Date()
    private var lastFrame = CGRect.zero
    private var wasForeground = false
    private var writing = false
    private var dragging = false
    private var barPinned = false
    private var bar: NSPanel?
    private var tip: NSPanel?
    private var overlay: NSPanel?
    private var tipText = ""
    private var quickToken: UUID?
    private(set) var captureCount = 0
    private(set) var translationRequestCount = 0
    var busy: Bool { phase == .reading || phase == .translating }
    var hasPage: Bool { !page.blocks.isEmpty }

    func start(mode requested: Mode = .page) {
        guard let app = AppleScriptRunner.frontmostApp(), let target = OfficeDocumentIdentity.capture(app) else {
            let token = QuickActionStatus.shared.begin("翻译文档")
            if !Permissions.accessibilityGranted { Permissions.requestAccessibility() }
            QuickActionStatus.shared.fail(token, message: "请先打开文档，并允许辅助功能读取当前窗口。")
            AppState.shared.capsuleExpanded = true; return
        }
        if isRunning, document?.matchesCurrent() == true, document?.app.processIdentifier == app.processIdentifier {
            setMode(requested); showBar(); return
        }
        bind(target)
        mode = requested
        enablePageReading()
        showBar(); tick()
    }
    private func bind(_ target: OfficeDocumentIdentity) {
        stop()
        document = target; documentTitle = target.title
        targetLanguageCode = AppSettings.shared.targetLanguageCode
        isRunning = true; barPinned = false; lastFrame = target.quartzFrame ?? .zero
        SelectionToolbarController.shared.hide(); SelectionCardController.shared.hide()
        AppState.shared.capsuleExpanded = false
        installMonitor()
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }
    private func enablePageReading() {
        if !Permissions.screenRecordingGranted {
            Permissions.requestScreenRecording()
            phase = .failed; status = "需要屏幕录制权限。授权后点击重试。"
        } else if !hasPage {
            dirty = true; lastChanged = .distantPast
            phase = autoUpdate ? .reading : .waiting
            status = autoUpdate ? "正在读取当前可见页…" : "自动更新已暂停 · 点击刷新当前页"
        } else if page.completed != page.blocks.count { translatePreparedPage() }
    }
    /// All Office selection entrances join the same document panel, even before page reading starts.
    @discardableResult func presentSelection(_ snapshot: SelectionSnapshot) -> Bool {
        if writing { return true }
        guard let app = NSRunningApplication(processIdentifier: snapshot.appID),
              let target = OfficeDocumentIdentity.capture(app) else { return false }
        if !isRunning || document?.app.processIdentifier != snapshot.appID || document?.matchesCurrent() != true { bind(target) }
        selectionTask?.cancel(); selectionTicket = UUID(); selectionLoading = false
        SelectionCardController.shared.hide()
        selection = snapshot; selectionStatus = snapshot.officeCandidate == nil ? "已选中 \(snapshot.text.count) 字 · 选择操作，结果在这里展开" : "已切换到选中文字 · 点击操作后读取选区"
        hideTip(); overlay?.orderOut(nil); showBar()
        return true
    }
    @discardableResult func presentResult(_ card: SelectionCardModel, snapshot: SelectionSnapshot) -> Bool {
        guard isRunning, document?.app.processIdentifier == snapshot.appID, document?.matchesCurrent() == true else { return false }
        result = card
        resultObserver = card.objectWillChange.sink { [weak self] in
            Task { @MainActor in self?.objectWillChange.send(); self?.showBar() }
        }
        hideTip(); overlay?.orderOut(nil); showBar()
        return true
    }
    func detachResult() { resultObserver = nil; result = nil; showBar() }
    func reopenResult() { showBar() }
    func returnToPage() {
        selectionTask?.cancel(); selectionTicket = UUID(); selectionLoading = false
        selection = nil; SelectionCardController.shared.hide()
        enablePageReading(); showBar(); tick()
    }
    func performSelection(_ action: SelectionAction) {
        guard let selected = selection, !selectionActionBusy else { return }
        selectionTask?.cancel(); selectionTicket = UUID()
        let ticket = selectionTicket
        selectionLoading = true; selectionStatus = "正在读取选中文字…"
        selectionTask = Task { @MainActor in
            defer { if selectionTicket == ticket { selectionLoading = false } }
            do {
                let captured: SelectionSnapshot
                if let candidate = selected.officeCandidate { captured = try await candidate.capture() }
                else { captured = selected }
                try Task.checkCancellation()
                guard isRunning, selectionTicket == ticket, document?.matchesCurrent() == true else { return }
                selection = captured
                if action == .copy {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(captured.text, forType: .string)
                    selectionStatus = "已复制选中文字 · \(captured.text.count) 字"
                } else {
                    selectionStatus = "已选中 \(captured.text.count) 字"
                    SelectionCardController.shared.perform(snapshot: captured, action: action)
                }
            } catch {
                guard !Task.isCancelled, selectionTicket == ticket else { return }
                selectionStatus = error.localizedDescription
            }
        }
    }
    func stop() {
        isRunning = false; selectionTask?.cancel(); selectionTicket = UUID(); selectionLoading = false
        selection = nil
        if result != nil { SelectionCardController.shared.hide() }
        resultObserver = nil; result = nil
        generation = UUID(); task?.cancel(); task = nil
        timer?.invalidate(); timer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil
        QuickActionStatus.shared.cancel(quickToken); quickToken = nil
        bar?.orderOut(nil); overlay?.orderOut(nil); hideTip()
        page.invalidate(); document = nil; documentTitle = ""; dirty = false; writing = false; dragging = false
        phase = .idle; status = "文档翻译已结束"
    }
    func setMode(_ mode: Mode) {
        self.mode = mode; hideTip(); overlay?.orderOut(nil)
        syncPage()
    }
    func changeLanguage() {
        guard isRunning else { return }
        AppSettings.shared.targetLanguageCode = targetLanguageCode
        generation = UUID(); task?.cancel(); hideTip(); overlay?.orderOut(nil)
        page.clearTranslations()
        if let result, !result.writing, !result.didWrite {
            result.targetLanguageCode = targetLanguageCode
            SelectionCardController.shared.retry(card: result)
        } else if !hasSelection && result == nil {
            if hasPage && !dirty { translatePreparedPage() } else { refresh() }
        }

    }
    func refresh() {
        guard isRunning else { return }
        invalidate(); lastChanged = .distantPast
        // A manual refresh works even with automatic updates paused.
        if foreground, !selectionActive { prepare() }
    }
    func pauseForSelection() { hideTip(); overlay?.orderOut(nil) }
    func beginAttachmentCapture() { hideTip(); overlay?.orderOut(nil); bar?.orderOut(nil) }
    func endAttachmentCapture() {
        document?.app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.showBar() }
    }
    func beginWrite() { writing = true; invalidate(); pauseForSelection(); bar?.orderOut(nil) }
    func endWrite() { writing = false; invalidate(); showBar() }
    func summarizePage() {
        guard let document, !page.blocks.isEmpty else { return }
        let all = page.blocks.map(\.source).joined(separator: "\n")
        let snapshot = SelectionSnapshot(text: String(all.prefix(12000)), appID: document.app.processIdentifier,
            appName: document.app.localizedName ?? "文档", canWrite: false, writeSession: nil, bounds: nil,
            targetDescription: documentTitle + " · 当前可见页" + (all.count > 12000 ? "（部分内容）" : ""))
        pauseForSelection()
        SelectionCardController.shared.perform(snapshot: snapshot, action: .summarize)
    }
    private var foreground: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == document?.app.processIdentifier ||
        (NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() && bar?.isKeyWindow == true)
    }
    private var selectionActive: Bool { writing || dragging || hasSelection || result != nil || SelectionToolbarController.shared.isVisible || SelectionCardController.shared.hasStandaloneResult }
    private func installMonitor() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel, .keyDown, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .magnify]) { [weak self] event in
            guard !OfficeInteractionState.isOwnEvent(event) else { return }
            Task { @MainActor in
                guard let self, self.isRunning, self.foreground else { return }
                if event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .keyDown {
                    if !self.writing {
                        self.selectionTask?.cancel(); self.selectionTicket = UUID(); self.selectionLoading = false; self.selection = nil
                        if self.result != nil { SelectionCardController.shared.hide() }
                    }
                }
                if event.type == .leftMouseDown { self.dragging = true }
                if event.type == .leftMouseUp { self.dragging = false; self.lastChanged = Date(); return }
                self.invalidate()
            }
        }
    }
    private func invalidate() {
        generation = UUID(); task?.cancel(); task = nil; page.invalidate()
        dirty = true; lastChanged = Date(); hideTip(); overlay?.orderOut(nil)
        phase = .waiting; status = autoUpdate ? "页面变化，准备更新当前可见内容…" : "页面已变化 · 点击刷新当前页"
        QuickActionStatus.shared.cancel(quickToken); quickToken = nil
    }
    private func tick() {
        guard isRunning, let document else { return }
        guard document.matchesCurrent() else { stop(); return }
        guard foreground else {
            wasForeground = false; bar?.orderOut(nil); overlay?.orderOut(nil); hideTip(); return
        }
        if !wasForeground { wasForeground = true; if !dirty { invalidate() } }
        if let frame = document.quartzFrame, frame != lastFrame { lastFrame = frame; barPinned = false; invalidate() }
        showBar()
        guard !selectionActive else { pauseForSelection(); return }
        if dirty && autoUpdate && Date().timeIntervalSince(lastChanged) > 0.4 { prepare() }
        syncPage()
        updateTip(at: NSEvent.mouseLocation)
    }
    private func prepare() {
        guard let document, foreground, !selectionActive else { return }
        generation = UUID(); task?.cancel(); dirty = false
        let id = generation
        phase = .reading; status = "正在读取当前可见页…"
        quickToken = QuickActionStatus.shared.begin("翻译当前页", detail: status)
        captureCount += 1
        task = Task {
            do {
                let snapshot = try await OfficePageCapture.capture(document)
                guard !Task.isCancelled, generation == id, isRunning, foreground, document.matchesCurrent() else { return }
                guard !snapshot.blocks.isEmpty else { throw CaptureError.providerUnavailable("当前可见页没有识别到文字，请滚动到正文后重试。") }
                page.load(snapshot)
                await translate(id: id)
            } catch {
                guard !Task.isCancelled, generation == id, isRunning else { return }
                phase = .failed; status = error.localizedDescription
                if let quickToken { QuickActionStatus.shared.fail(quickToken, message: status) }
            }
        }
    }
    private func translatePreparedPage() {
        phase = .translating; status = "正在准备译文…"
        let id = generation
        quickToken = QuickActionStatus.shared.begin("翻译当前页", detail: "正在准备译文…")
        task = Task { await translate(id: id) }
    }
    private func translate(id: UUID) async {
        let ticket = page.ticket, blocks = page.blocks
        let settings = AppSettings.shared
        let target = TargetLanguage.find(targetLanguageCode) ?? settings.targetLanguage
        let source = settings.sourceLanguage, provider = settings.providerID, fallback = settings.fallbackToApple, config = settings.providerConfig
        phase = .translating; status = "准备译文 · 0 / \(blocks.count) 段"
        do {
            for start in stride(from: 0, to: blocks.count, by: 10) {
                try Task.checkCancellation()
                let indices = Array(start..<min(start + 10, blocks.count))
                translationRequestCount += 1
                let result = try await TranslateProgress.$requestSink.withValue({ _, _ in }) {
                    try await TranslateRouter.translate(texts: indices.map { blocks[$0].source }, source: source, target: target,
                        preferred: provider, fallbackToApple: fallback, config: config)
                }
                guard !Task.isCancelled, generation == id, isRunning, document?.matchesCurrent() == true,
                      page.apply(result.texts, indices: indices, ticket: ticket) else { return }
                status = "准备译文 · \(page.completed) / \(blocks.count) 段 · 已完成的内容可悬停查看"
                syncPage(redraw: true)
            }
            phase = .ready; status = "当前可见页已就绪 · \(page.completed) 段 · 悬停直接查看译文"
            syncPage(redraw: true)
            if let quickToken {
                QuickActionStatus.shared.finish(quickToken, result: "当前可见页已准备 \(page.completed) 段译文。", detail: "在文档控制条切换悬停与当前页翻译。")
            }
        } catch {
            guard !Task.isCancelled, generation == id, isRunning else { return }
            phase = .failed; status = "部分内容未完成：" + error.localizedDescription
            if let quickToken { QuickActionStatus.shared.fail(quickToken, message: status) }
        }
    }
    private func showBar() {
        guard isRunning, foreground, !writing else { return }
        if bar == nil {
            let p = Self.panel(title: "LingoOS 文档阅读", mouseThrough: false)
            p.contentView = NSHostingView(rootView: OfficeReadingToolbar(controller: self, page: page))
            bar = p
        }
        guard let bar, let window = document?.quartzFrame else { return }
        let screen = Self.screen(for: window)
        let width = min(660, min(window.width - 24, screen.width - 16))
        let height = min(Self.panelHeight(width: width, result: result), screen.height - 12)
        if !barPinned || bar.frame.width != width {
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            let origin = CGPoint(x: window.midX - width / 2, y: top - window.minY - 145 - height)
            bar.setFrame(Self.clamped(CGRect(origin: origin, size: CGSize(width: width, height: height)), to: screen), display: true)
            barPinned = true
        } else if abs(bar.frame.height - height) > 1 {
            // Grow downward from the existing header instead of moving to the cursor.
            bar.setFrame(Self.clamped(CGRect(x: bar.frame.minX, y: bar.frame.maxY - height, width: width, height: height), to: screen), display: true)
        }
        if !bar.isVisible { bar.orderFrontRegardless() }
    }
    func pinBar() { barPinned = true }
    static func panelHeight(width: CGFloat, result: SelectionCardModel?) -> CGFloat {
        let header: CGFloat = width < 540 ? 156 : 120
        guard let result else { return header }
        if result.conversationReady || result.operation == .explain {
            return header + 500
        }
        let style = NSMutableParagraphStyle(); style.lineSpacing = 4
        let textHeight = (result.translation as NSString).boundingRect(with: CGSize(width: max(240, width - 36), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.systemFont(ofSize: 14), .paragraphStyle: style]).height
        return header + min(330, max(result.editingTranslation ? 220 : 100, ceil(textHeight) + 80)) + 52
    }
    private func syncPage(redraw: Bool = false) {
        // Hover results may appear progressively, but painting a partial page mixes source
        // and target text and is especially confusing in a spreadsheet. Reveal the page
        // overlay atomically only after every visible block has a translation.
        guard isRunning, foreground, !selectionActive, !dirty, mode == .page,
              phase == .ready, !page.blocks.isEmpty, page.completed == page.blocks.count else {
            overlay?.orderOut(nil); return
        }
        if overlay == nil {
            let p = Self.panel(title: "LingoOS 当前页译文", mouseThrough: true)
            p.level = .floating; p.hasShadow = false; p.contentView = OfficePageCanvas(); overlay = p
        }
        guard let overlay else { return }
        if redraw || !overlay.isVisible {
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            let rect = page.viewport
            overlay.setFrame(CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height), display: true)
            if let canvas = overlay.contentView as? OfficePageCanvas {
                canvas.viewport = rect; canvas.blocks = page.blocks; canvas.layout = page.layout; canvas.needsDisplay = true
            }
        }
        if !overlay.isVisible { overlay.orderFrontRegardless() }
    }
    private func updateTip(at mouse: CGPoint) {
        guard mode == .hover, !dirty, !selectionActive, bar?.frame.contains(mouse) != true else { hideTip(); return }
        let point = CGPoint(x: mouse.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - mouse.y)
        guard let block = page.hit(at: point) else { hideTip(); return }
        let text = block.translation ?? (phase == .failed ? "这段暂未完成，请在控制条重试。" : "这段译文正在准备…")
        if tip == nil { tip = Self.panel(title: "LingoOS 悬停译文", mouseThrough: true) }
        guard let tip else { return }
        let visible = NSScreen.screens.first(where: { $0.frame.contains(mouse) })?.visibleFrame ?? .zero
        let size = OfficeHoverBubble.size(text: text, visible: visible.size)
        if text != tipText {
            tipText = text; tip.contentView = NSHostingView(rootView: OfficeHoverBubble(text: text))
        }
        tip.setFrame(Self.clamped(CGRect(x: mouse.x + 12, y: mouse.y - size.height - 18, width: size.width, height: size.height), to: visible.insetBy(dx: 6, dy: 6)), display: true)
        if !tip.isVisible { tip.orderFrontRegardless() }
    }
    private func hideTip() { tip?.orderOut(nil) }
    static func panel(title: String, mouseThrough: Bool) -> NSPanel {
        let p = LingoFocusablePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = title; p.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        p.isFloatingPanel = true; p.becomesKeyOnlyIfNeeded = false; p.hidesOnDeactivate = false
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.ignoresMouseEvents = mouseThrough
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; p.isReleasedWhenClosed = false
        return p
    }
    static func screen(for quartz: CGRect) -> CGRect {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let point = CGPoint(x: quartz.midX, y: top - quartz.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
    }
    static func clamped(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        let size = CGSize(width: min(rect.width, bounds.width), height: min(rect.height, bounds.height))
        return CGRect(x: min(max(rect.minX, bounds.minX), bounds.maxX - size.width), y: min(max(rect.minY, bounds.minY), bounds.maxY - size.height), width: size.width, height: size.height)
    }
    static func preview(phase: Phase = .ready, selection: Bool = false, result: SelectionCardModel? = nil) -> OfficeReadingController {
        let controller = OfficeReadingController()
        if selection { controller.selection = SelectionSnapshot(text: "The project is going well.", appID: getpid(), appName: "WPS", canWrite: false, writeSession: nil, bounds: nil); controller.selectionStatus = "已选中 26 字 · 选择操作，结果在这里展开" }
        controller.result = result
        controller.phase = phase; controller.targetLanguageCode = "zh-Hans"
        controller.documentTitle = "示例文档.docx"
        controller.status = phase == .ready ? "当前可见页已就绪 · 12 段 · 悬停直接查看译文" : phase == .failed ? "部分内容未完成，请重试。" : "准备译文 · 4 / 12 段 · 已完成的内容可悬停查看"
        return controller
    }
}
