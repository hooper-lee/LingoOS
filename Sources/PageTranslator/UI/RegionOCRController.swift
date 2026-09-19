import AppKit
import SwiftUI

/// OCR mode with region selection: ⌥S dims the screen, the user drags a rectangle, we OCR just
/// that region and overlay the translation on top of it (games, images, canvas, remote desktop).
@MainActor
final class RegionOCRController: NSObject, NSWindowDelegate {

    static let shared = RegionOCRController()

    private var captureWindow: NSWindow?
    private var statusToken: UUID?
    private var ocrTask: Task<Void, Never>?
    private var resultPanel: NSPanel?
    private var dragStart: NSPoint?
    private var dragCurrent: NSPoint?
    private var selectionView: SelectionOverlayView?

    func start() {
        guard captureWindow == nil else { return }
        ocrTask?.cancel()
        let id = QuickActionStatus.shared.begin("截图翻译", detail: "拖拽框选区域 · Esc 取消")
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

    private var monitor: Any?

    private func handle(event: NSEvent) -> NSEvent? {
        switch event.type {
        case .keyDown:
            if event.keyCode == 53 { cancel() }   // Esc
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
                cancel(restoreCapsule: false)
                ocrTask = Task { await self.runOCR(rect: rect, token: id) }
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

    private func runOCR(rect: CGRect, token: UUID) async {
        let settings = AppSettings.shared
        do {
            let quartzRect = CGRect(x: rect.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY, width: rect.width, height: rect.height)
            try await Task.sleep(nanoseconds: 180_000_000)
            let page = try await OCRCapture().capture(maxBlocks: settings.maxBlocks, region: quartzRect)
            guard statusToken == token, !Task.isCancelled else { return }
            CapsuleController.shared.suspendedForCapture = false
            CapsuleController.shared.sync()
            guard !page.texts.isEmpty else { throw CaptureError.providerUnavailable("选区内没有识别到文字，请重新框选。") }
            let result = try await TranslateRouter.translate(texts: page.texts,
                                                             source: settings.sourceLanguage,
                                                             target: settings.targetLanguage,
                                                             preferred: settings.providerID,
                                                             fallbackToApple: settings.fallbackToApple,
                                                             config: settings.providerConfig)
            guard statusToken == token, !Task.isCancelled else { return }
            showResult(lines: result.texts, at: rect)
            QuickActionStatus.shared.finish(token, result: result.texts.joined(separator: "\n")) { [weak self] in self?.resultPanel?.orderFrontRegardless() }
        } catch {
            guard statusToken == token, !Task.isCancelled else { return }
            CapsuleController.shared.suspendedForCapture = false
            CapsuleController.shared.sync()
            QuickActionStatus.shared.fail(token, message: error.localizedDescription)
            showResult(lines: ["识别/翻译失败：\(error.localizedDescription)"], at: rect)
        }
    }

    private func showResult(lines: [String], at rect: CGRect) {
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
        panel.contentViewController = NSHostingController(rootView: AnyView(EmptyView()))
        return panel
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

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                FloatingPanelDragArea(title: title, icon: icon)
                Button(action: onClose) {
                    Image(systemName: "xmark").frame(width: 24, height: 28)
                }.buttonStyle(.plain).help("关闭结果浮层")
            }.padding(.horizontal, 14).padding(.vertical, 7)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 14, weight: .medium)).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text("可滚动查看 · 拖动边缘调整大小").font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                } label: { Label(copyTitle, systemImage: "doc.on.doc").font(.system(size: 11)) }
                    .buttonStyle(.borderless).disabled(lines.isEmpty)
            }.padding(12)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.10)))
    }
}
