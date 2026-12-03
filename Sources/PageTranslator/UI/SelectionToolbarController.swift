import AppKit
import SwiftUI
import Combine

/// Watches selection gestures; compatibility probing never copies text or calls a provider.
@MainActor
final class SelectionToolbarController {
    static let shared = SelectionToolbarController()
    private var panel: NSPanel?
    private let model = SelectionToolbarModel()
    private var snapshot: SelectionSnapshot?
    private var monitors: [Any] = []
    private var observers: Set<AnyCancellable> = []
    private var pending: Task<Void, Never>?
    private var mouseStart: CGPoint?
    private var installedWithAccessibility = false
    var isVisible: Bool { panel?.isVisible ?? false }

    func install() {
        guard monitors.isEmpty else { return }
        OfficeInteractionState.shared.install()
        installEventMonitors()
        if observers.isEmpty {
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
                .receive(on: DispatchQueue.main).sink { [weak self] note in
                    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
                    self?.pending?.cancel()
                    self?.dismissIfUnpinned()
                    SelectionCardController.shared.dismissIfUnpinned()
                }.store(in: &observers)
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
                .receive(on: DispatchQueue.main).sink { [weak self] _ in
                    self?.refreshMonitorsIfAccessibilityChanged()
                }.store(in: &observers)
            AppSettings.shared.$showSelectionToolbar.dropFirst().removeDuplicates().sink { [weak self] enabled in
                if !enabled { self?.pending?.cancel(); self?.hide() }
            }.store(in: &observers)
        }
    }

    private func installEventMonitors() {
        installedWithAccessibility = Permissions.accessibilityGranted
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .keyDown, .keyUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            Task { @MainActor in self?.handle(event, local: false) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event, local: true) }
            return event
        }) { monitors.append(local) }
    }

    func refreshMonitorsIfAccessibilityChanged() {
        guard !installedWithAccessibility && Permissions.accessibilityGranted else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        installEventMonitors()
        QuickTriggerMonitor.shared.reinstallIfNeeded()
    }
    func stop() {
        pending?.cancel()
        monitors.forEach(NSEvent.removeMonitor); monitors.removeAll(); observers.removeAll()
        hide()
    }
    private func handle(_ event: NSEvent, local: Bool) {
        guard !OfficeInteractionState.isOwnEvent(event) else { return }
        let point = NSEvent.mouseLocation
        let overToolbar = (panel.map { $0.isVisible && $0.frame.contains(point) } ?? false)
            || OfficeReadingController.shared.contains(point)
            || CapsuleController.shared.contains(point)
        let overResult = SelectionCardController.shared.contains(point)
        if event.type == .keyDown && event.keyCode == 53 {
            guard OfficeReadingController.shared.result?.writing != true else { return }
            pending?.cancel(); hide()
            let reader = OfficeReadingController.shared
            if reader.isRunning {
                if reader.hasSelection || reader.result != nil { reader.returnToPage() } else { reader.stop() }
            }
            SelectionCardController.shared.hide(); return
        }
        if event.type == .keyDown && !local {
            pending?.cancel()
            dismissIfUnpinned(); SelectionCardController.shared.dismissIfUnpinned()
        }
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            pending?.cancel()
            if !overToolbar && !overResult {
                dismissIfUnpinned(); SelectionCardController.shared.dismissIfUnpinned()
            }
            mouseStart = local ? nil : point
            return
        }
        guard !local, AppSettings.shared.showSelectionToolbar, Permissions.accessibilityGranted,
              !overToolbar, !overResult,
              let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        if event.type == .leftMouseUp {
            if SelectionGesture.isMouseSelection(start: mouseStart, end: point, clickCount: event.clickCount) { schedule(app: app, point: point) }
            mouseStart = nil
        } else if event.type == .keyUp && SelectionGesture.isKeyboardSelection(key: event.keyCode, modifiers: event.modifierFlags) {
            schedule(app: app, point: point)
        }
    }
    private func schedule(app: NSRunningApplication, point: CGPoint) {
        pending?.cancel()
        pending = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 220_000_000) } catch { return }
            // Qt can update its native Copy command slightly after the mouse-up event.
            for attempt in 0..<2 {
                guard !Task.isCancelled, AppSettings.shared.showSelectionToolbar,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
                if let selection = Self.captureSelection(from: app) { present(selection, near: point); return }
                guard attempt == 0, ClipboardSelectionCandidate.supports(app.bundleIdentifier) else { return }
                do { try await Task.sleep(nanoseconds: 160_000_000) } catch { return }
            }
        }
    }
    func showForSelection() {
        pending?.cancel()
        hide()
        guard Permissions.accessibilityGranted else {
            Permissions.reportMissingAccessibility(feature: "划词翻译")
            return
        }
        refreshMonitorsIfAccessibilityChanged()
        guard let app = AppleScriptRunner.frontmostApp(), let selection = Self.captureSelection(from: app) else {
            let token = QuickActionStatus.shared.begin("划词工具条")
            QuickActionStatus.shared.fail(token, message: "请先选中文字；当前应用若不提供选区，可使用截图翻译。")
            AppState.shared.capsuleExpanded = true; CapsuleController.shared.sync()
            return
        }
        present(selection, near: NSEvent.mouseLocation)
    }
    private static func captureSelection(from app: NSRunningApplication) -> SelectionSnapshot? {
        // WPS exposes ribbon fields through AX, but not its document body. Never mistake
        // a selected font name or search query for the document selection.
        if app.bundleIdentifier == "com.kingsoft.wpsoffice.mac" { return OfficeEditSession.candidate(app: app) }
        return SelectionSnapshot.capture(from: app) ?? ClipboardSelectionCandidate.candidate(app: app)
    }
    func present(_ selection: SelectionSnapshot, near point: CGPoint) {
        // Selecting text in Office follows the same lightweight, deferred flow as browsers:
        // selection alone only shows this toolbar. The document reading/navigation panel is
        // opened explicitly from the pet bubble or a document action.
        OfficeReadingController.shared.pauseForSelection()
        snapshot = selection
        model.editable = selection.canWrite
        model.appName = selection.appName
        model.customActions = AppSettings.shared.customSelectionActions.filter(\.enabled)
        let panel = ensurePanel()
        let anchor = selection.bounds.map { CGPoint(x: $0.midX, y: $0.minY) } ?? point
        let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = Self.size(editable: selection.canWrite, customCount: model.customActions.count)
        if !model.pinned {
            panel.setFrame(Self.frame(near: anchor, size: size, visible: visible,
                                      preferAbove: selection.clipboardCandidate != nil), display: true)
        } else {
            let pinnedScreen = NSScreen.screens.first(where: { $0.frame.contains(panel.frame.origin) })?.visibleFrame ?? visible
            panel.setFrame(Self.frame(near: CGPoint(x: panel.frame.minX + size.width / 2, y: panel.frame.maxY + 10),
                                      size: size, visible: pinnedScreen), display: true)
        }
        panel.orderFrontRegardless()
    }
    func performCustom(_ custom: CustomSelectionAction) {
        guard let snapshot else { return }
        if snapshot.officeCandidate != nil || snapshot.clipboardCandidate != nil {
            panel?.orderOut(nil)
            let token = QuickActionStatus.shared.begin("读取 \(snapshot.appName) 选区", detail: "正在读取当前选中文字…")
            pending = Task { @MainActor in
                do {
                    let captured: SelectionSnapshot
                    if let candidate = snapshot.officeCandidate { captured = try await candidate.capture() }
                    else if let candidate = snapshot.clipboardCandidate { captured = try await candidate.capture() }
                    else { return }
                    try Task.checkCancellation()
                    QuickActionStatus.shared.cancel(token)
                    SelectionCardController.shared.performCustom(snapshot: captured, customAction: custom)
                } catch {
                    if Task.isCancelled { QuickActionStatus.shared.cancel(token); return }
                    QuickActionStatus.shared.fail(token, message: error.localizedDescription)
                    AppState.shared.capsuleExpanded = true; CapsuleController.shared.sync()
                }
            }
            return
        }
        panel?.orderOut(nil)
        SelectionCardController.shared.performCustom(snapshot: snapshot, customAction: custom)
    }
    func perform(_ action: SelectionAction) {
        if OfficeReadingController.shared.hasSelection {
            OfficeReadingController.shared.performSelection(action); return
        }
        guard let snapshot else { return }
        if snapshot.officeCandidate != nil || snapshot.clipboardCandidate != nil {
            panel?.orderOut(nil)
            let token = QuickActionStatus.shared.begin("读取 \(snapshot.appName) 选区", detail: "正在读取当前选中文字…")
            pending = Task { @MainActor in
                do {
                    let captured: SelectionSnapshot
                    if let candidate = snapshot.officeCandidate { captured = try await candidate.capture() }
                    else if let candidate = snapshot.clipboardCandidate { captured = try await candidate.capture() }
                    else { return }
                    try Task.checkCancellation()
                    if action == .copy {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(captured.text, forType: .string)
                        QuickActionStatus.shared.finish(token, result: captured.text, detail: "已复制选区")
                    } else {
                        QuickActionStatus.shared.cancel(token)
                        SelectionCardController.shared.perform(snapshot: captured, action: action)
                    }
                } catch {
                    if Task.isCancelled { QuickActionStatus.shared.cancel(token); return }
                    QuickActionStatus.shared.fail(token, message: error.localizedDescription)
                    AppState.shared.capsuleExpanded = true; CapsuleController.shared.sync()
                }
            }
            return
        }
        if action == .copy {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(snapshot.text, forType: .string)
            if !model.pinned { hide() }
            return
        }
        panel?.orderOut(nil)
        SelectionCardController.shared.perform(snapshot: snapshot, action: action)
    }
    func hide() { panel?.orderOut(nil); snapshot = nil; model.pinned = false }
    func dismissIfUnpinned() { if !model.pinned { hide() } }
    static func size(editable: Bool, customCount: Int = 0) -> CGSize {
        let base: CGFloat = editable ? 562 : 424
        guard customCount > 0 else { return CGSize(width: base, height: 46) }
        let inlineWidth = CGFloat(min(2, customCount)) * 88
        let overflowWidth: CGFloat = customCount > 2 ? 34 : 0
        return CGSize(width: base + 12 + inlineWidth + overflowWidth, height: 46)
    }
    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 424, height: 46),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "LingoOS 划词工具条"
        panel.isFloatingPanel = true; panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = true; panel.hidesOnDeactivate = false
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView:
            SelectionToolbarView(
                model: model,
                onAction: { [weak self] in self?.perform($0) },
                onCustomAction: { [weak self] in self?.performCustom($0) },
                onClose: { [weak self] in self?.hide() }
            ))
        self.panel = panel
        return panel
    }
    static func frame(near point: CGPoint, size: CGSize, visible: CGRect, preferAbove: Bool = false) -> CGRect {
        let size = CGSize(width: min(size.width, visible.width), height: min(size.height, visible.height))
        var y = preferAbove ? point.y + 16 : point.y - size.height - 10
        if preferAbove && y + size.height > visible.maxY { y = point.y - size.height - 10 }
        else if y < visible.minY { y = point.y + 14 }
        return CGRect(x: min(max(point.x - size.width / 2, visible.minX), visible.maxX - size.width),
                      y: min(max(y, visible.minY), visible.maxY - size.height), width: size.width, height: size.height)
    }
}
