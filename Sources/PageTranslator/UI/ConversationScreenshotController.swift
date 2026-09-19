import AppKit

/// Region picker used by the explanation composer. It returns the image without OCR or
/// translation so the user's visual question and selected-text context stay in one request.
@MainActor
final class ConversationScreenshotController {
    static let shared = ConversationScreenshotController()

    private var window: NSWindow?
    private var monitor: Any?
    private var startPoint: NSPoint?
    private var currentPoint: NSPoint?
    private var overlay: SelectionOverlayView?
    private var completion: ((Result<ExplanationAttachment, Error>) -> Void)?

    func start(completion: @escaping (Result<ExplanationAttachment, Error>) -> Void) {
        guard window == nil else {
            completion(.failure(CaptureError.providerUnavailable("截图框选已在进行中。")))
            return
        }
        guard Permissions.screenRecordingGranted else {
            Permissions.requestScreenRecording()
            completion(.failure(CaptureError.permissionMissing("需要“屏幕录制”权限才能把截图加入解释。授权后请重新截图。")))
            return
        }
        self.completion = completion
        CapsuleController.shared.suspendedForCapture = true
        CapsuleController.shared.sync()

        let bounds = NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .screenSaver
        window.isOpaque = false
        window.backgroundColor = .black.withAlphaComponent(0.25)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hasShadow = false
        let overlay = SelectionOverlayView()
        overlay.hint = "拖拽框选要加入对话的画面　·　Esc 取消"
        window.contentView = overlay
        self.overlay = overlay
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .keyDown:
            if event.keyCode == 53 { cancel() }
            return nil
        case .leftMouseDown:
            startPoint = NSEvent.mouseLocation
            currentPoint = startPoint
            return nil
        case .leftMouseDragged:
            currentPoint = NSEvent.mouseLocation
            overlay?.rect = selectedRect.offsetBy(dx: -(window?.frame.minX ?? 0), dy: -(window?.frame.minY ?? 0))
            return nil
        case .leftMouseUp:
            let rect = selectedRect
            guard rect.width > 24, rect.height > 24 else { cancel(); return nil }
            let callback = completion
            cleanup()
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            let quartz = CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
            Task {
                do {
                    try await Task.sleep(nanoseconds: 180_000_000)
                    callback?(.success(try await OCRCapture.conversationAttachment(rect: quartz)))
                } catch {
                    callback?(.failure(error))
                }
            }
            return nil
        default:
            return event
        }
    }

    private var selectedRect: CGRect {
        guard let first = startPoint, let second = currentPoint else { return .zero }
        return CGRect(x: min(first.x, second.x), y: min(first.y, second.y),
                      width: abs(first.x - second.x), height: abs(first.y - second.y))
    }

    func cancel() {
        let callback = completion
        cleanup()
        callback?(.failure(CancellationError()))
    }

    private func cleanup() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window?.orderOut(nil)
        window = nil
        overlay = nil
        startPoint = nil
        currentPoint = nil
        completion = nil
        CapsuleController.shared.suspendedForCapture = false
        CapsuleController.shared.sync()
    }
}
