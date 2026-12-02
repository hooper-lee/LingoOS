import Foundation
import Combine
import AppKit
import Carbon.HIToolbox

/// Carbon-based global hotkeys (no third-party dependencies, works without Accessibility rights).
final class HotkeyCenter: ObservableObject {
    @Published private(set) var registrationIssues: [String] = []
    private var registeredSpecs: [UInt32: HotkeySpec] = [:]

    typealias Action = () -> Void

    static let shared = HotkeyCenter()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: Action] = [:]
    private var handlerRef: EventHandlerRef?
    private var nextID: UInt32 = 1

    private init() { installHandler() }

    // MARK: - Registration

    @discardableResult
    func register(_ spec: HotkeySpec, id: String, action: @escaping Action) -> Bool {
        let token = token(for: id)
        unregister(id: id)

        let names = [
            "panel": "划词翻译",
            "region": "截图翻译",
            "regionOCRCopy": "截图仅提字",
            "input": "输入翻译",
            "inject": "网页翻译",
            "ocr": "整窗 OCR",
            "summarize": "总结当前页面",
            "clipboard": "剪贴板历史",
        ]
        let name = names[id] ?? id
        guard !registeredSpecs.values.contains(spec) else {
            registrationIssues.append("\(name)：\(spec.displayString) 与另一项重复，请修改快捷键。")
            return false
        }
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: token)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(spec.keyCode,
                                         spec.carbonModifiers,
                                         hotKeyID,
                                         GetApplicationEventTarget(),
                                         0,
                                         &ref)
        guard status == noErr, let ref else {
            registrationIssues.append("\(name)：\(spec.displayString) 注册失败，可能已被其他应用占用。")
            Log.warn("RegisterEventHotKey failed for \(id): \(status)")
            return false
        }
        registeredSpecs[token] = spec
        refs[token] = ref
        actions[token] = action
        return true
    }

    func unregister(id: String) {
        let token = token(for: id)
        if let ref = refs.removeValue(forKey: token) { UnregisterEventHotKey(ref) }
        actions.removeValue(forKey: token)
        registeredSpecs.removeValue(forKey: token)
    }

    func unregisterAll() {
        for (_, ref) in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        registeredSpecs.removeAll()
        registrationIssues.removeAll()
        actions.removeAll()
    }

    // MARK: - Internals

    private static let signature: OSType = {
        let chars: [UInt8] = Array("PTHK".utf8)
        return (OSType(chars[0]) << 24) | (OSType(chars[1]) << 16) | (OSType(chars[2]) << 8) | OSType(chars[3])
    }()

    private var tokens: [String: UInt32] = [:]

    private func token(for id: String) -> UInt32 {
        if let existing = tokens[id] { return existing }
        let value = nextID
        nextID += 1
        tokens[id] = value
        return value
    }

    private func installHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                        eventKind: UInt32(kEventHotKeyPressed))
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let userData, let event else { return noErr }
            let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event,
                                           EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID),
                                           nil,
                                           MemoryLayout<EventHotKeyID>.size,
                                           nil,
                                           &hotKeyID)
            guard status == noErr else { return status }
            DispatchQueue.main.async { center.actions[hotKeyID.id]?() }
            return noErr
        }, 1, &eventType, selfPointer, &handlerRef)
    }

    deinit {
        unregisterAll()
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
