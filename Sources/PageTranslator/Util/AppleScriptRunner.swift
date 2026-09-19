import Foundation
import AppKit

enum AppleScriptError: LocalizedError {
    case executionFailed(String, Int32)
    case notRunning(String)

    var errorDescription: String? {
        switch self {
        case .executionFailed(let msg, let code):
            return "AppleScript 执行失败 (\(code)): \(msg)"
        case .notRunning(let app):
            return "\(app) 当前没有打开的窗口。"
        }
    }
}

/// Runs AppleScript **in-process** so that macOS Automation (TCC) prompts are attributed to
/// PageTranslator itself rather than to a stray `osascript` binary.
///
/// `NSAppleScript` is documented as main-thread only, so every call hops to the main actor.
enum AppleScriptRunner {

    static func run(_ source: String) async throws -> String {
        try await MainActor.run {
            var error: NSDictionary?
            guard let script = NSAppleScript(source: source) else {
                throw AppleScriptError.executionFailed("无法编译脚本", -1)
            }
            let descriptor = script.executeAndReturnError(&error)
            if let error {
                let number = error[NSAppleScript.errorNumber] as? Int32 ?? -1
                let message = error[NSAppleScript.errorMessage] as? String ?? "unknown"
                throw AppleScriptError.executionFailed(message, number)
            }
            if let s = descriptor.stringValue { return s }
            if descriptor.descriptorType == typeSInt32 { return String(descriptor.int32Value) }
            if descriptor.descriptorType == typeBoolean { return descriptor.booleanValue ? "true" : "false" }
            return ""
        }
    }

    /// True when the given bundle identifier has at least one running process.
    static func isRunning(bundleID: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated }
    }

    /// Frontmost regular application, ignoring our own accessory process.
    ///
    /// When the floating panel has focus, *we* are frontmost; in that case fall back to the last
    /// application the user actually activated (see `LastActiveAppTracker`).
    static func frontmostApp() -> NSRunningApplication? {
        let selfBundle = Bundle.main.bundleIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != selfBundle {
            return front
        }
        return LastActiveAppTracker.shared.last
    }
}
