import AppKit
import SwiftUI

/// Read or summarize the current page without moving the user into the workspace.
@MainActor
final class ContextResultController {
    static let shared = ContextResultController()
    private var panel: NSPanel?
    func show(title: String, text: String, atScreenEdge: Bool = false) {
        let panel = self.panel ?? NSPanel(contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.title = "LingoOS · " + title
        panel.isFloatingPanel = true; panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = true; panel.hidesOnDeactivate = false
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.minSize = NSSize(width: 360, height: 180)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView:
            RegionResultView(lines: [text], title: title, icon: "doc.text.magnifyingglass", copyTitle: "复制内容", onClose: { [weak panel] in panel?.orderOut(nil) }))
        let cursor = NSEvent.mouseLocation
        let visible = NSScreen.screens.first(where: { $0.frame.contains(cursor) })?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        var frame = RegionOCRController.resultFrame(lines: [text], region: NSRect(x: cursor.x + 12, y: cursor.y, width: 480, height: 10), visible: visible)
        if atScreenEdge {
            frame.origin.x = max(visible.minX, visible.maxX - frame.width - 16)
            frame.origin.y = max(visible.minY, visible.maxY - frame.height - 72)
        }
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }
}
