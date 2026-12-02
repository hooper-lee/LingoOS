import AppKit

/// Holds always-on-top pinned screenshot windows on the desktop.
@MainActor
final class PinnedScreenshotController {
    static let shared = PinnedScreenshotController()

    private var panels: [PinnedScreenshotPanel] = []

    func pin(cgImage: CGImage, at globalRect: CGRect) {
        let clampedRect = CGRect(
            x: globalRect.minX,
            y: globalRect.minY,
            width: max(48, globalRect.width),
            height: max(48, globalRect.height)
        )
        let panel = PinnedScreenshotPanel(cgImage: cgImage, initialFrame: clampedRect) { [weak self] closed in
            self?.panels.removeAll { $0 === closed }
        } onCloseAll: { [weak self] in
            self?.closeAll()
        }
        panels.append(panel)
        panel.orderFrontRegardless()
    }

    func closeAll() {
        let all = panels
        panels.removeAll()
        for panel in all {
            panel.orderOut(nil)
        }
    }
}

private final class PinnedScreenshotPanel: NSPanel {
    let cgImage: CGImage
    private let baseSize: NSSize
    private var zoomScale: CGFloat = 1.0
    private let onClose: (PinnedScreenshotPanel) -> Void
    private let onCloseAll: () -> Void

    init(
        cgImage: CGImage,
        initialFrame: CGRect,
        onClose: @escaping (PinnedScreenshotPanel) -> Void,
        onCloseAll: @escaping () -> Void
    ) {
        self.cgImage = cgImage
        self.baseSize = initialFrame.size
        self.onClose = onClose
        self.onCloseAll = onCloseAll

        super.init(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false

        let view = PinnedImageView(panel: self, cgImage: cgImage)
        contentView = view
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            closePin()
            return
        }
        super.keyDown(with: event)
    }

    func adjustZoom(deltaY: CGFloat) {
        guard abs(deltaY) > 0.01 else { return }
        let factor: CGFloat = deltaY > 0 ? 1.06 : 0.94
        let nextZoom = min(4.0, max(0.25, zoomScale * factor))
        guard abs(nextZoom - zoomScale) > 0.001 else { return }
        zoomScale = nextZoom

        let newSize = NSSize(
            width: max(48, (baseSize.width * zoomScale).rounded()),
            height: max(48, (baseSize.height * zoomScale).rounded())
        )
        let center = NSPoint(x: frame.midX, y: frame.midY)
        let nextFrame = NSRect(
            x: center.x - newSize.width / 2,
            y: center.y - newSize.height / 2,
            width: newSize.width,
            height: newSize.height
        )
        setFrame(nextFrame, display: true)
    }

    func resetSize() {
        zoomScale = 1.0
        let center = NSPoint(x: frame.midX, y: frame.midY)
        let nextFrame = NSRect(
            x: center.x - baseSize.width / 2,
            y: center.y - baseSize.height / 2,
            width: baseSize.width,
            height: baseSize.height
        )
        setFrame(nextFrame, display: true)
    }

    func closePin() {
        orderOut(nil)
        onClose(self)
    }

    func closeAllPins() {
        onCloseAll()
    }
}

private final class PinnedImageView: NSView {
    private weak var owner: PinnedScreenshotPanel?
    private let image: NSImage

    init(panel: PinnedScreenshotPanel, cgImage: CGImage) {
        self.owner = panel
        self.image = NSImage(cgImage: cgImage, size: panel.frame.size)
        super.init(frame: NSRect(origin: .zero, size: panel.frame.size))
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSColor.black.withAlphaComponent(0.18).setStroke()
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        outer.lineWidth = 1
        outer.stroke()

        NSColor.white.withAlphaComponent(0.55).setStroke()
        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 5, yRadius: 5)
        inner.lineWidth = 1
        inner.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            owner?.closePin()
            return
        }
        NSCursor.closedHand.push()
        owner?.performDrag(with: event)
        NSCursor.pop()
    }

    override func scrollWheel(with event: NSEvent) {
        owner?.adjustZoom(deltaY: event.scrollingDeltaY)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let owner else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: "复制图片", action: #selector(copyPinImage), keyEquivalent: "").target = self
        menu.addItem(withTitle: "翻译图片文字", action: #selector(translatePinImage), keyEquivalent: "").target = self
        menu.addItem(withTitle: "提取文字 (OCR)", action: #selector(extractPinText), keyEquivalent: "").target = self
        menu.addItem(withTitle: "识别二维码", action: #selector(scanPinQR), keyEquivalent: "").target = self
        menu.addItem(withTitle: "发送到 AI 助手", action: #selector(sendPinToAI), keyEquivalent: "").target = self
        menu.addItem(withTitle: "另存为 PNG…", action: #selector(savePinPNG), keyEquivalent: "").target = self
        menu.addItem(.separator())

        let opacityItem = NSMenuItem(title: "透明度", action: nil, keyEquivalent: "")
        let opacityMenu = NSMenu()
        for pct in [100, 85, 65, 40] {
            let item = NSMenuItem(title: "\(pct)%", action: #selector(setPinOpacity(_:)), keyEquivalent: "")
            item.tag = pct
            item.target = self
            item.state = Int((owner.alphaValue * 100).rounded()) == pct ? .on : .off
            opacityMenu.addItem(item)
        }
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)

        menu.addItem(withTitle: "恢复原始大小", action: #selector(resetPinSize), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "关闭贴图（双击也可关闭）", action: #selector(closeThisPin), keyEquivalent: "").target = self
        menu.addItem(withTitle: "关闭全部贴图", action: #selector(closeEveryPin), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func copyPinImage() {
        guard let owner else { return }
        ScreenshotRenderer.copyToPasteboard(owner.cgImage)
    }

    @objc private func translatePinImage() {
        guard let owner else { return }
        RegionOCRController.shared.runOCROnImage(owner.cgImage, at: owner.frame, mode: .translate)
    }

    @objc private func extractPinText() {
        guard let owner else { return }
        RegionOCRController.shared.runOCROnImage(owner.cgImage, at: owner.frame, mode: .extractOnly)
    }

    @objc private func scanPinQR() {
        guard let owner else { return }
        RegionOCRController.shared.scanQR(in: owner.cgImage, at: owner.frame)
    }

    @objc private func sendPinToAI() {
        guard let owner else { return }
        RegionOCRController.shared.sendImageToAI(owner.cgImage)
    }

    @objc private func savePinPNG() {
        guard let owner else { return }
        RegionOCRController.shared.savePNG(owner.cgImage)
    }

    @objc private func setPinOpacity(_ sender: NSMenuItem) {
        owner?.alphaValue = CGFloat(sender.tag) / 100.0
    }

    @objc private func resetPinSize() { owner?.resetSize() }
    @objc private func closeThisPin() { owner?.closePin() }
    @objc private func closeEveryPin() { owner?.closeAllPins() }
}
