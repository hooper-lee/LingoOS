import Foundation

/// Recovery is driven by Speech's documented domain/code, not an English error string.
/// https://developer.apple.com/documentation/speech/sfspeechrecognitiontask/error
struct LiveCaptionsIssue: Equatable {
    enum Kind: Equatable {
        case dictationDisabled, microphonePermission, speechPermission, screenRecordingPermission, restricted
        case languageUnavailable, noMicrophone, noSpeech, interrupted
    }

    let kind: Kind
    var details: String? = nil

    var title: String {
        switch kind {
        case .dictationDisabled: return "需要开启系统听写"
        case .microphonePermission: return "需要麦克风权限"
        case .speechPermission: return "需要语音识别权限"
        case .screenRecordingPermission: return "需要屏幕与系统音频录制权限"
        case .restricted: return "字幕受到系统限制"
        case .languageUnavailable: return "当前语音语言尚未就绪"
        case .noMicrophone: return "没有可用的麦克风"
        case .noSpeech: return "暂未识别到语音"
        case .interrupted: return "语音识别已中断"
        }
    }

    var message: String {
        switch kind {
        case .dictationDisabled:
            return "系统关闭了 Siri 与听写，实时字幕暂时无法识别声音。请在「系统设置 → 键盘 → 听写」开启听写，等待所选语言准备完成后，回到这里重试。"
        case .microphonePermission:
            return "请在「系统设置 → 隐私与安全性 → 麦克风」允许 LingoOS 使用麦克风，然后重试。"
        case .speechPermission:
            return "请在「系统设置 → 隐私与安全性 → 语音识别」允许 LingoOS 使用语音识别，然后重试。"
        case .screenRecordingPermission:
            return "采集系统声音需要 macOS「屏幕与系统音频录制」权限。请在系统设置中开启 LingoOS 权限，必要时重启应用后重试。"
        case .restricted:
            return "系统限制了麦克风或语音识别权限。请检查屏幕使用时间或设备管理限制；受管理的设备可能需要联系管理员。"
        case .languageUnavailable:
            return "所选语言的本地识别服务或语言资源暂不可用。请在「系统设置 → 键盘 → 听写」检查语言并等待资源准备完成，或选择其他语音语言后重试。"
        case .noMicrophone:
            return "请在「系统设置 → 声音 → 输入」选择可用的麦克风，然后重试。"
        case .noSpeech:
            return "这次没有识别到说话声。请检查麦克风输入，重试后对着麦克风说话。"
        case .interrupted:
            return "系统语音识别服务暂时无法继续。本次字幕记录已保留，可以重试。"
        }
    }

    var settingsPane: Permissions.SettingsPane? {
        switch kind {
        case .dictationDisabled, .languageUnavailable: return .dictation
        case .microphonePermission: return .microphone
        case .speechPermission: return .speechRecognition
        case .screenRecordingPermission: return .screenRecording
        case .noMicrophone, .noSpeech: return .soundInput
        case .restricted, .interrupted: return nil
        }
    }

    var settingsLabel: String {
        switch kind {
        case .dictationDisabled, .languageUnavailable: return "打开听写设置"
        case .microphonePermission: return "打开麦克风权限"
        case .speechPermission: return "打开语音识别权限"
        case .screenRecordingPermission: return "打开录屏与系统音频权限"
        case .noMicrophone, .noSpeech: return "打开声音设置"
        case .restricted, .interrupted: return "打开系统设置"
        }
    }

    static func recognition(_ error: Error) -> Self {
        var current = error as NSError
        var chain: [NSError] = []
        // Some OS releases wrap the useful Speech error in an assistant-service error.
        for _ in 0..<8 {
            chain.append(current)
            guard let underlying = current.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
            current = underlying
        }
        let details = chain.map { "\($0.domain) (\($0.code)) · \($0.localizedDescription)" }.joined(separator: "\n")
        for error in chain.reversed() {
            let kind: Kind?
            switch (error.domain, error.code) {
            case ("kLSRErrorDomain", 201): kind = .dictationDisabled
            case ("kLSRErrorDomain", 102): kind = .languageUnavailable
            case ("kAFAssistantErrorDomain", 1700): kind = .speechPermission
            case ("kAFAssistantErrorDomain", 1110): kind = .noSpeech
            default: kind = nil
            }
            if let kind { return Self(kind: kind, details: details) }
        }
        return Self(kind: .interrupted, details: details)
    }
}
