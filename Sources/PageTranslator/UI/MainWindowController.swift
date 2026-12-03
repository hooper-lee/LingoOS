import AppKit
import SwiftUI

/// The single main window that replaces the old trio (menu-bar popover + floating panel +
/// separate settings window).
///
/// The Dock entry remains available so closing or hiding the window never loses the workspace.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {

    static let shared = MainWindowController()

    private var window: NSWindow?

    var currentWindow: NSWindow? { window }
    var isVisible: Bool { window?.isVisible ?? false }

    /// True while the window is actually in front of the user (not closed, not miniaturized).
    var isWindowOnScreen: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized
    }

    func show(pane: AppState.MainPane? = nil) {
        if let pane {
            AppState.shared.mainPane = pane
        }
        let window = ensureWindow()
        if window.isMiniaturized { window.deminiaturize(nil) }
        // Follow the cursor's Space/screen: the window does not join all Spaces (the capsule
        // does), so without this it can end up "open" on a Space the user is not looking at.
        let targetScreen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main
        if let targetScreen, window.screen != targetScreen {
            let frame = window.frame
            let visible = targetScreen.visibleFrame
            window.setFrameOrigin(NSPoint(x: visible.midX - frame.width / 2,
                                          y: visible.midY - frame.height / 2))
        }
        NSApp.setActivationPolicy(.regular)
        ensureVisibleFrame(window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        CapsuleController.shared.sync()
    }

    func hide() {
        window?.orderOut(nil)
        NSApp.setActivationPolicy(.regular)
        // Update the optional launcher after the main window is hidden.
        DispatchQueue.main.async { CapsuleController.shared.sync() }
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    /// Temporarily tuck the window away so screen/AX capture sees the app behind us.
    /// Deliberately does NOT touch the activation policy or the capsule.
    func orderOutForCapture() {
        window?.orderOut(nil)
    }

    func orderInAfterCapture() {
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func ensureVisibleFrame(_ window: NSWindow) {
        guard let visible = (NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        frame.size.width = min(max(780, frame.width), visible.width)
        frame.size.height = min(max(540, frame.height), visible.height)
        frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
        frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        window.setFrame(frame, display: true)
    }

    // MARK: - Construction

    private func ensureWindow() -> NSWindow {
        if let window { return window }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "LingoOS"
        window.titleVisibility = .visible
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 540)
        window.setFrameAutosaveName("LingoOSWorkspaceV3")
        // canJoinAllSpaces: without it the window can be "open" on a Space the user
        // is not on (same display, different Space share one NSScreen, so repositioning
        // cannot help). Behaves like every other menu-bar utility window.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self

        let controller = NSHostingController(rootView: AnyView(MainView()
            .environmentObject(AppState.shared)
            .environmentObject(AppSettings.shared)))
        controller.sizingOptions = []
        window.contentViewController = controller

        window.center()
        ensureVisibleFrame(window)
        self.window = window
        return window
    }

    // MARK: - NSWindowDelegate

    nonisolated func windowWillClose(_ notification: Notification) {
        _ = MainActor.assumeIsolated {
            // Only a window opened by THE CURRENT run counts: closing a stale window from an
            // earlier run must not swallow this run's results.
            if AppState.shared.busy, AppState.shared.windowOpenedByCurrentRun {
                AppState.shared.userClosedWindowDuringRun = true
            }
            NSApp.setActivationPolicy(.regular)
            DispatchQueue.main.async { CapsuleController.shared.sync() }
        }
    }

    nonisolated func windowDidMiniaturize(_ notification: Notification) {
        _ = MainActor.assumeIsolated {
            DispatchQueue.main.async { CapsuleController.shared.sync() }
        }
    }

    nonisolated func windowDidDeminiaturize(_ notification: Notification) {
        _ = MainActor.assumeIsolated { CapsuleController.shared.sync() }
    }
}
