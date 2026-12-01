import SwiftUI
import AppKit

/// Borderless non-activating panels are read-only by default. Interactive result panels use
/// this subclass so a clicked text field can become first responder without the panel taking
/// focus merely because it was shown.
final class LingoFocusablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Shared title-bar interaction for translation result panels.
struct FloatingPanelDragArea: View {
    let title: String
    let icon: String
    var onDrag: () -> Void = {}
    var body: some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .allowsHitTesting(false)
            FloatingPanelDragHandle(onDrag: onDrag)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 28)
        .help("按住标题栏拖动浮层")
    }
}

/// Native dragging preserves the selected text and does not compete with scrolling or buttons.
struct FloatingPanelDragHandle: NSViewRepresentable {
    var onDrag: () -> Void = {}
    var onClick: () -> Void = {}
    var onDoubleClick: () -> Void = {}
    var onRightClick: (NSEvent) -> Void = { _ in }
    var onHover: (Bool) -> Void = { _ in }
    var onMove: (CGPoint) -> Void = { _ in }
    var immediateClick: Bool = false
    var cursor: NSCursor = .openHand
    func makeNSView(context: Context) -> FloatingPanelDragView {
        let view = FloatingPanelDragView()
        view.onDrag = onDrag; view.onClick = onClick; view.onDoubleClick = onDoubleClick
        view.onRightClick = onRightClick
        view.onHover = onHover; view.onMove = onMove; view.immediateClick = immediateClick
        view.cursor = cursor
        return view
    }
    func updateNSView(_ nsView: FloatingPanelDragView, context: Context) {
        nsView.onDrag = onDrag; nsView.onClick = onClick; nsView.onDoubleClick = onDoubleClick
        nsView.onRightClick = onRightClick
        nsView.onHover = onHover; nsView.onMove = onMove; nsView.immediateClick = immediateClick
        if nsView.cursor != cursor {
            nsView.cursor = cursor
            nsView.window?.invalidateCursorRects(for: nsView)
        }
    }
}
final class FloatingPanelDragView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var onDrag: () -> Void = {}
    var onClick: () -> Void = {}
    var onDoubleClick: () -> Void = {}
    var onRightClick: (NSEvent) -> Void = { _ in }
    var onHover: (Bool) -> Void = { _ in }
    var onMove: (CGPoint) -> Void = { _ in }
    var immediateClick = false
    var cursor: NSCursor = .openHand

    private var tracking: NSTrackingArea?
    private var pendingClick: DispatchWorkItem?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { onHover(true); updateLook(event) }
    override func mouseExited(with event: NSEvent) {
        onHover(false)
        onMove(.zero)
    }
    override func mouseMoved(with event: NSEvent) { updateLook(event) }

    private func updateLook(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.width > 0, bounds.height > 0 else { return }
        onMove(CGPoint(x: max(-1, min(1, (point.x - bounds.midX) / (bounds.width / 2))),
                       y: max(-1, min(1, (point.y - bounds.midY) / (bounds.height / 2)))))
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        pendingClick?.cancel()
        let origin = window.frame.origin
        window.performDrag(with: event)
        if window.frame.origin != origin {
            onDrag()
        } else if immediateClick {
            onClick()
        } else if event.clickCount >= 2 {
            onDoubleClick()
        } else {
            // Wait for the double-click interval. Expanding immediately on click one would put
            // the expanded action row underneath click two and accidentally fire an action.
            let work = DispatchWorkItem { [weak self] in self?.onClick() }
            pendingClick = work
            DispatchQueue.main.asyncAfter(deadline: .now() + min(0.28, NSEvent.doubleClickInterval), execute: work)
        }
    }
    override func rightMouseDown(with event: NSEvent) {
        pendingClick?.cancel()
        onRightClick(event)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }
}
