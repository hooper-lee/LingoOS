import Foundation
import AppKit

/// Remembers the last *non-PageTranslator* application that was activated.
///
/// Why this exists: clicking a button in the floating panel makes PageTranslator the frontmost
/// application, so `NSWorkspace.shared.frontmostApplication` returns *us* and capture would have
/// no target. The previous fallback ("highest PID wins") was nonsense; the correct answer is the
/// app the user was in just before they invoked us.
final class LastActiveAppTracker: Sendable {

    static let shared = LastActiveAppTracker()

    private let lock = NSLock()
    nonisolated(unsafe) private var _last: NSRunningApplication?

    var last: NSRunningApplication? {
        lock.lock()
        defer { lock.unlock() }
        return _last
    }

    static func isUserFacingApp(_ app: NSRunningApplication) -> Bool {
        guard app.bundleIdentifier != Bundle.main.bundleIdentifier else { return false }
        let name = app.localizedName ?? ""
        let bundle = (app.bundleIdentifier ?? "").lowercased()
        if bundle.contains(".helper") || bundle.contains(".renderer")
            || name.hasSuffix(" Helper") || name.hasSuffix(" Renderer") {
            return false
        }
        return true
    }

    func start() {
        if let front = NSWorkspace.shared.frontmostApplication, Self.isUserFacingApp(front) {
            lock.lock(); _last = front; lock.unlock()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  Self.isUserFacingApp(app) else { return }
            guard let self else { return }
            self.lock.lock()
            self._last = app
            self.lock.unlock()
        }
    }
}
