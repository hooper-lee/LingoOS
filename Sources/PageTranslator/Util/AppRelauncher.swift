import AppKit

/// Relaunches the app in place.
///
/// Why this exists: macOS evaluates Accessibility (and Screen Recording) grants per process at
/// launch. If the user ticks the switch *after* the app started, the running process keeps seeing
/// "denied" forever — `AXIsProcessTrusted()` returns false even though System Settings shows ON,
/// and a freshly launched process sees true. The only remedy is a restart, so we offer a button
/// instead of making the user quit and re-open manually.
enum AppRelauncher {

    @MainActor
    static func relaunch() {
        let bundlePath = Bundle.main.bundleURL.path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // `-n` forces a new instance even though one is already running.
        task.arguments = ["-n", bundlePath]
        do {
            try task.run()
        } catch {
            Log.error("relaunch failed: \(error.localizedDescription)")
            return
        }
        // Give the new instance a moment to come up before we go away.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            NSApp.terminate(nil)
        }
    }
}
