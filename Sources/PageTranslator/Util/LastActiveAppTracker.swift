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

    func start() {
        let selfBundle = Bundle.main.bundleIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != selfBundle {
            lock.lock(); _last = front; lock.unlock()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != selfBundle else { return }
            guard let self else { return }
            self.lock.lock()
            self._last = app
            self.lock.unlock()
        }
    }
}
