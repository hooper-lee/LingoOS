import AppKit
import SwiftUI

/// OCR mode with region selection: ⌥S dims the screen, the user drags a rectangle, we OCR just
/// that region and overlay the translation on top of it (games, images, canvas, remote desktop).
@MainActor
final class RegionOCRController: NSObject, NSWindowDelegate {

    static let shared = RegionOCRController()

    enum Mode: Sendable {
        case translate
        case extractOnly
    }

    private var captureWindow: NSWindow?
    private var statusToken: UUID?
    private var ocrTask: Task<Void, Never>?
    private var retranslateTask: Task<Void, Never>?
    private var resultPanel: NSPanel?
    private var activeResultModel: RegionResultModel?
    private var dragStart: NSPoint?
    private var dragCurrent: NSPoint?
    private var selectionView: SelectionOverlayView?
    private var currentMode: Mode = .translate

    func start(mode: Mode = .translate) {
        guard captureWindow == nil else { return }
        ocrTask?.cancel()
        retranslateTask?.cancel()
        currentMode = mode
        let title = mode == .extractOnly ? "截图提字" : "截图翻译"
        let id = QuickActionStatus.shared.begin(title, detail: "拖拽框选区域 · Tab 切换模式 · Esc 取消")
        statusToken = id
        guard Permissions.screenRecordingGranted else {
            QuickActionStatus.shared.fail(id, message: "需要屏幕录制权限，请授权后重新截图。")
            Permissions.requestScreenRecording(); return
        }
        CapsuleController.shared.suspendedForCapture = true
        CapsuleController.shared.sync()
        resultPanel?.orderOut(nil)

        let screenBounds = NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let window = NSWindow(contentRect: screenBounds,
                              styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.level = .screenSaver
        window.isOpaque = false
        window.backgroundColor = .black.withAlphaComponent(0.25)
        window.ignoresMouseEvents = false
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hasShadow = false

        let overlay = SelectionOverlayView()
        overlay.hint = Self.overlayHint(for: mode)
        window.contentView = overlay
        selectionView = overlay
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        captureWindow = window

        // Event monitor for the drag.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event: event)
        }
    }

    private static func overlayHint(for mode: Mode) -> String {
        switch mode {
        case .translate:
            return "拖拽框选要翻译的区域　·　Tab 切换为仅提字　·　Esc 取消"
        case .extractOnly:
            return "拖拽框选要提取文字的区域（纯 OCR 自动复制）　·　Tab 切换为截图翻译　·　Esc 取消"
        }
    }

    private var monitor: Any?

    private func handle(event: NSEvent) -> NSEvent? {
        switch event.type {
        case .keyDown:
            if event.keyCode == 53 { cancel() }   // Esc
            else if event.keyCode == 48 {         // Tab
                currentMode = currentMode == .translate ? .extractOnly : .translate
                selectionView?.hint = Self.overlayHint(for: currentMode)
                selectionView?.needsDisplay = true
            }
            return nil
        case .leftMouseDown:
            dragStart = NSEvent.mouseLocation
            dragCurrent = dragStart
            return nil
        case .leftMouseDragged:
            dragCurrent = NSEvent.mouseLocation
            selectionView?.rect = currentRect().offsetBy(dx: -(captureWindow?.frame.minX ?? 0), dy: -(captureWindow?.frame.minY ?? 0))
            return nil
        case .leftMouseUp:
            let rect = currentRect()
            if rect.width > 24, rect.height > 24, let id = statusToken {
                let mode = currentMode
                cancel(restoreCapsule: false)
                ocrTask = Task { await self.runOCR(rect: rect, token: id, mode: mode) }
            } else { cancel() }
            return nil
        default:
            return event
        }
    }

    private func currentRect() -> CGRect {
        guard let a = dragStart, let b = dragCurrent else { return .zero }
        // Mouse coords are bottom-left origin, same as CGWindowList/screencapture -R.
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                      width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    func cancel(restoreCapsule: Bool = true) {
        if restoreCapsule {
            QuickActionStatus.shared.cancel(statusToken)
            CapsuleController.shared.suspendedForCapture = false
            CapsuleController.shared.sync()
        }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        captureWindow?.orderOut(nil)
        captureWindow = nil
        dragStart = nil
        dragCurrent = nil
    }

    private func runOCR(rect: CGRect, token: UUID, mode: Mode) async {
        let settings = AppSettings.shared
        do {
            let quartzRect = CGRect(x: rect.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY, width: rect.width, height: rect.height)
            try await Task.sleep(nanoseconds: 180_000_000)
            let rawLines = try await OCRCapture.captureLines(region: quartzRect)
            guard statusToken == token, !Task.isCancelled else { return }
            CapsuleController.shared.suspendedForCapture = false
            CapsuleController.shared.sync()
            let smartUnwrap = settings.ocrSmartUnwrap
            let sourceLines = OCRCapture.mergeLines(rawLines, smartUnwrap: smartUnwrap, minimumLength: 1)
            guard !sourceLines.isEmpty else { throw CaptureError.providerUnavailable("选区内没有识别到文字，请重新框选。") }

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
                showResult(model: model, at: rect)
                QuickActionStatus.shared.finish(token, result: joined, detail: "已提取文字并复制到剪贴板") { [weak self] in
                    self?.resultPanel?.orderFrontRegardless()
                }
                return
            }

            let result = try await TranslateRouter.translate(texts: sourceLines,
                                                             source: settings.sourceLanguage,
                                                             target: settings.targetLanguage,
                                                             preferred: settings.providerID,
                                                             fallbackToApple: settings.fallbackToApple,
                                                             config: settings.providerConfig)
            guard statusToken == token, !Task.isCancelled else { return }
            let model = RegionResultModel(
                mode: .translate,
                rawLines: rawLines,
                sourceLines: sourceLines,
                translatedLines: result.texts,
                smartUnwrap: smartUnwrap,
                displayTab: .translated
            )
            showResult(model: model, at: rect)
            QuickActionStatus.shared.finish(token, result: result.texts.joined(separator: "\n")) { [weak self] in self?.resultPanel?.orderFrontRegardless() }
        } catch {
            guard statusToken == token, !Task.isCancelled else { return }
            CapsuleController.shared.suspendedForCapture = false
            CapsuleController.shared.sync()
            QuickActionStatus.shared.fail(token, message: error.localizedDescription)
            showResult(lines: ["识别/翻译失败：\(error.localizedDescription)"], at: rect)
        }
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

/// Dims nothing itself (the window does); draws the live selection rectangle + handles.
final class SelectionOverlayView: NSView {
    var rect: CGRect = .zero { didSet { needsDisplay = true } }
    var hint = "拖拽框选要翻译的区域　·　Esc 取消"

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        guard rect.width > 2, rect.height > 2 else {
            // hint text
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.9),
                .paragraphStyle: paragraph,
            ]
            let size = (hint as NSString).size(withAttributes: attrs)
            let origin = NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
            (hint as NSString).draw(at: origin, withAttributes: attrs)
            return
        }
        // convert bottom-left-origin rect to view coords (view is flipped? NSWindow content isn't flipped by default)
        let viewRect = rect
        context.setFillColor(NSColor.clear.cgColor)
        context.clear(bounds)
        // darken outside
        context.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
        context.fill(bounds)
        context.clear(viewRect)
        // border + handles
        context.setStrokeColor(NSColor.systemBlue.cgColor)
        context.setLineWidth(2)
        context.stroke(viewRect)
        context.setFillColor(NSColor.systemBlue.cgColor)
        for corner in [CGPoint(x: viewRect.minX, y: viewRect.minY), CGPoint(x: viewRect.maxX, y: viewRect.minY),
                       CGPoint(x: viewRect.minX, y: viewRect.maxY), CGPoint(x: viewRect.maxX, y: viewRect.maxY)] {
            context.fill(CGRect(x: corner.x - 4, y: corner.y - 4, width: 8, height: 8))
        }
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
