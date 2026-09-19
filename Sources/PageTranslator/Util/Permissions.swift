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
