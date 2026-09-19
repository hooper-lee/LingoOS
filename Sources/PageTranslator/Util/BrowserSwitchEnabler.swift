import Foundation
import AppKit

/// Turns the browser's "Allow JavaScript from Apple Events" switch on programmatically.
///
/// The menu item (Chrome: 显示 → 开发者 → …; Safari: 开发 → …) is just a UI over a plain
/// user-defaults key, so we can write it directly and spare the user hunting through menus:
///
///   * Chromium family: `AllowJavaScriptAppleEvents`
///   * Safari:          `AllowJavaScriptFromAppleEvents`
///
/// Chromium reads it at launch, so a browser relaunch is offered as a second step. Chrome
/// restores its tabs/windows on relaunch, so this is not destructive.
enum BrowserSwitchEnabler {

    static func prefKey(for bundleID: String) -> String? {
        switch bundleID {
        case "com.apple.Safari":
            return "AllowJavaScriptFromAppleEvents"
        case "com.google.Chrome", "com.google.Chrome.canary", "com.microsoft.edgemac",
             "com.brave.Browser", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
             "com.operasoftware.Opera":
            return "AllowJavaScriptAppleEvents"
        default:
            return nil
        }
    }

    /// Current state of the switch, read straight from the browser's defaults domain.
    static func isEnabled(bundleID: String) -> Bool {
        if isEnabledViaPrefFile(bundleID: bundleID) { return true }
        guard let key = prefKey(for: bundleID) else { return false }
        return UserDefaults(suiteName: bundleID)?.bool(forKey: key) ?? false
    }

    @discardableResult
    static func enable(bundleID: String) -> Bool {
        guard let key = prefKey(for: bundleID) else { return false }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        task.arguments = ["write", bundleID, key, "-bool", "true"]
        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus == 0
        } catch {
            Log.error("defaults write failed for \(bundleID): \(error.localizedDescription)")
            return false
        }
    }

    /// Modern Chromium (>= ~M120) no longer reads the NSUserDefaults key; the menu toggle
    /// persists `browser.allow_javascript_apple_events` in the browser's own `Local State`
    /// JSON. Patch that file while the browser is quit (otherwise the browser overwrites it
    /// on exit), then relaunch.
    static func localStateURL(for bundleID: String) -> URL? {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support")
        switch bundleID {
        case "com.google.Chrome":        return base.appendingPathComponent("Google/Chrome/Local State")
        case "com.google.Chrome.canary": return base.appendingPathComponent("Google/Chrome Canary/Local State")
        case "com.microsoft.edgemac":    return base.appendingPathComponent("Microsoft Edge/Local State")
        case "com.brave.Browser":        return base.appendingPathComponent("BraveSoftware/Brave-Browser/Local State")
        default:                         return nil
        }
    }

    @discardableResult
    static func enableViaPrefFile(bundleID: String) -> Bool {
        guard let url = localStateURL(for: bundleID),
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }

        var browser = root["browser"] as? [String: Any] ?? [:]
        browser["allow_javascript_apple_events"] = true
        root["browser"] = browser

        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else { return false }
        do {
            try out.write(to: url, options: [.atomic])
            return true
        } catch {
            Log.error("Local State write failed: \(error.localizedDescription)")
            return false
        }
    }

    /// True when the browser's own pref store says the switch is on.
    static func isEnabledViaPrefFile(bundleID: String) -> Bool {
        guard let url = localStateURL(for: bundleID),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let browser = root["browser"] as? [String: Any] else { return false }
        return browser["allow_javascript_apple_events"] as? Bool ?? false
    }

    /// Gracefully quits the browser, patches its pref store, and reopens it.
    /// The quit sends an Apple Event, which is also what triggers the one-time
    /// "PageTranslator wants to control <Browser>" Automation prompt.
    /// Tabs/windows are restored by the browser on relaunch.
    @MainActor
    static func relaunch(bundleID: String) async {
        let profile = BrowserProfile.profile(for: bundleID)
        if let profile {
            _ = try? await AppleScriptRunner.run("tell application \"\(profile.appleScriptName)\" to quit")
        }
        // Wait for the process to actually exit so it cannot overwrite our patch on shutdown.
        for _ in 0..<20 {
            let alive = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .contains { !$0.isTerminated }
            if !alive { break }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        enableViaPrefFile(bundleID: bundleID)
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.open(url)
        }
    }

    /// The browsers we can flip, for the settings UI.
    static let manageable: [(name: String, bundleID: String)] = [
        ("Google Chrome", "com.google.Chrome"),
        ("Safari", "com.apple.Safari"),
        ("Microsoft Edge", "com.microsoft.edgemac"),
        ("Brave", "com.brave.Browser"),
        ("Arc", "company.thebrowser.Browser"),
    ]
}

extension BrowserSwitchEnabler {
    /// Live check: run a trivial script through the browser. Returns a human-readable verdict.
    /// Chrome 152 ignores both the NSUserDefaults key and its Local State key when written
    /// externally, and ignores synthetic/AX clicks on the menu item, so the only reliable way
    /// to flip it is a human clicking  显示 → 开发者 → 允许 Apple 事件中的 JavaScript.
    static func probe(bundleID: String) async -> String {
        guard let profile = BrowserProfile.profile(for: bundleID), profile.supportsJavaScript else {
            return "该浏览器不支持脚本通道"
        }
        do {
            let result = try await BrowserScriptCapture(profile: profile).executeJavaScript("1+1")
            return result.trimmingCharacters(in: .whitespaces) == "2"
                ? "已开启 ✅"
                : "返回异常：\(result)"
        } catch {
            return "仍关闭 ❌（\(error.localizedDescription.prefix(60))…）"
        }
    }
}
