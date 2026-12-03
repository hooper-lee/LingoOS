import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

/// Permission checks and recovery links into System Settings.
enum Permissions {

    // MARK: - Accessibility (AX capture)

    static var accessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    /// Triggers the system prompt / opens System Settings.
    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    static var isTranslocated: Bool {
        isTranslocated(bundlePath: Bundle.main.bundlePath)
    }

    static func isTranslocated(bundlePath: String) -> Bool {
        bundlePath.contains("/AppTranslocation/")
    }

    static var isOutsideApplications: Bool {
        isOutsideApplications(bundlePath: Bundle.main.bundlePath)
    }

    static func isOutsideApplications(bundlePath: String) -> Bool {
        isTranslocated(bundlePath: bundlePath)
            || (bundlePath.hasSuffix(".app") && !bundlePath.hasPrefix("/Applications/"))
    }

    static func accessibilityDiagnosticMessage(bundlePath: String = Bundle.main.bundlePath) -> String {
        if isTranslocated(bundlePath: bundlePath) {
            return "当前是从临时压缩包目录直接运行的，macOS 不会保存辅助功能授权。请先退出 LingoOS，把 LingoOS.app 拖到「应用程序」文件夹后再从「应用程序」重新打开。"
        }
        if isOutsideApplications(bundlePath: bundlePath) {
            return "当前运行位置不在「应用程序」中（\(bundlePath)），系统可能无法匹配你在系统设置中勾选的辅助功能权限。请移到「应用程序」后重启；若已在「应用程序」并开启开关，请点下方「一键修复权限」后重启 App。"
        }
        return "系统尚未向当前版本的 LingoOS 授予「辅助功能」权限。如果你在系统设置中看到开关已是打开状态，通常是覆盖更新后旧版授权记录失效或尚未重启 App——点下方「一键修复权限」重置旧记录并重新勾选，再点「重启 App」即可恢复。"
    }

    @MainActor private static var promptedAccessibilityThisSession = false

    @MainActor
    static func reportMissingAccessibility(feature: String, existingToken: UUID? = nil) {
        if !promptedAccessibilityThisSession {
            promptedAccessibilityThisSession = true
            requestAccessibility()
        }
        let token = existingToken ?? QuickActionStatus.shared.begin(feature)
        QuickActionStatus.shared.fail(token, message: accessibilityDiagnosticMessage())
        AppState.shared.capsuleExpanded = true
        CapsuleController.shared.sync()
    }

    // MARK: - Automation (Apple Events -> browsers)
    //
    // There is no "check" API for Automation; the prompt fires the first time we actually
    // send an event. We probe with a harmless `count windows` call.

    static func requestAutomation() async -> String? {
        do {
            _ = try await AppleScriptRunner.run(#"tell application "System Events" to get name of first process whose frontmost is true"#)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Screen Recording (OCR capture)

    static var screenRecordingGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
    }

    // MARK: - Stale TCC Recovery (after ad-hoc upgrade overwrites /Applications/LingoOS.app)

    static let resettableTCCServices = ["Accessibility", "ScreenCapture", "AppleEvents"]

    /// Clears stale TCC entries keyed to an older build's ad-hoc code requirement,
    /// then triggers fresh permission prompts for the running bundle.
    static func resetStaleTCCPermissions() -> String {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.hooper.LingoOS"
        var succeeded = 0
        for service in resettableTCCServices {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            task.arguments = ["reset", service, bundleID]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = pipe
            do {
                try task.run()
                let deadline = DispatchTime.now() + .seconds(4)
                while task.isRunning && DispatchTime.now() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if task.isRunning { task.terminate() }
                if task.terminationStatus == 0 { succeeded += 1 }
            } catch {
                Log.warn("tccutil reset \(service) failed: \(error.localizedDescription)")
            }
        }
        DispatchQueue.main.async {
            requestAccessibility()
            requestScreenRecording()
            openSettings(pane: .accessibility)
        }
        if succeeded == resettableTCCServices.count {
            return "已重置旧版权限记录（\(succeeded)/\(resettableTCCServices.count)）。请在弹出的「系统设置」中重新勾选 LingoOS 的辅助功能与屏幕录制，完成后点「重启 App 使权限生效」。"
        }
        return "已尝试重置旧版权限记录（成功 \(succeeded)/\(resettableTCCServices.count) 项）。若系统设置中开关仍异常，请选中 LingoOS 点左下角「-」删掉旧条目后点「+」重加，再重启 App。"
    }

    // MARK: - Deep links into System Settings

    static func openSettings(pane: SettingsPane) {
        if let url = URL(string: pane.url) {
            NSWorkspace.shared.open(url)
        }
    }

    enum SettingsPane: String, CaseIterable, Identifiable {
        case accessibility
        case screenRecording
        case automation
        case translationLanguages
        case dictation
        case microphone
        case speechRecognition
        case soundInput

        var id: String { rawValue }

        var url: String {
            switch self {
            case .accessibility:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            case .screenRecording:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            case .automation:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
            case .translationLanguages:
                return "x-apple.systempreferences:com.apple.Localization-Settings.extension"
            case .dictation:
                return "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
            case .microphone:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
            case .speechRecognition:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
            case .soundInput:
                return "x-apple.systempreferences:com.apple.Sound-Settings.extension"
            }
        }

        var displayName: String {
            switch self {
            case .accessibility: return "辅助功能"
            case .screenRecording: return "屏幕录制"
            case .automation: return "自动化"
            case .translationLanguages: return "语言与地区"
            case .dictation: return "键盘与听写"
            case .microphone: return "麦克风"
            case .speechRecognition: return "语音识别"
            case .soundInput: return "声音输入"
            }
        }
    }
}
