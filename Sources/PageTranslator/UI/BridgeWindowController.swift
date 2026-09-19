import Foundation
import AppKit
import SwiftUI

/// Hosts `TranslationBridgeView` in an invisible, off-screen window so that Apple's
/// `.translationTask` modifier stays mounted for the whole lifetime of the app.
///
/// (It cannot live in the `MenuBarExtra` content — that view hierarchy only exists while the
/// popover is open, and the floating panel is created lazily.)
@MainActor
final class BridgeWindowController {

    static let shared = BridgeWindowController()

    private var window: NSWindow?

    func install() {
        guard window == nil else { return }

        let window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 1, height: 1),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: TranslationBridgeView())
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.level = .normal
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()

        self.window = window
        Log.debug("translation bridge window installed")
    }
}
