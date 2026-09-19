import AppKit

/// Captures source text and editing identity before the nonactivating toolbar appears.
@MainActor
struct SelectionSnapshot {
    let text: String
    let appID: pid_t
    let appName: String
    let canWrite: Bool
    let writeSession: (any SelectionWritingSession)?
    let bounds: CGRect?
    var officeCandidate: OfficeEditSession? = nil
    var clipboardCandidate: ClipboardSelectionCandidate? = nil
    var targetDescription: String = "原选区"
    var readOnlyNote: String? = nil

    static func capture(from app: NSRunningApplication) -> SelectionSnapshot? {
        guard Permissions.accessibilityGranted, !app.isTerminated,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var raw: CFTypeRef?
        var focused: AXUIElement?
        if AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
           let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() {
            focused = unsafeBitCast(raw, to: AXUIElement.self)
        }
        let role = focused.flatMap { string($0, kAXRoleAttribute) } ?? ""
        let subrole = focused.flatMap { string($0, kAXSubroleAttribute) } ?? ""
        guard role != "AXSecureTextField", subrole != "AXSecureTextField" else { return nil }
        let text = focused.flatMap { string($0, kAXSelectedTextAttribute) } ?? string(root, kAXSelectedTextAttribute) ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let writable = focused.map { element in
            var selectedWritable: DarwinBoolean = false
            var valueWritable: DarwinBoolean = false
            AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &selectedWritable)
            AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &valueWritable)
            let textInput = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(role)
            return selectedWritable.boolValue || (textInput && valueWritable.boolValue)
        } ?? false
        let session = writable ? WriteBackSession(app: app) : nil
        var bounds: CGRect?
        if let focused {
            var range: CFTypeRef?
            if AXUIElementCopyAttributeValue(focused, kAXSelectedTextRangeAttribute as CFString, &range) == .success, let range {
                var rawBounds: CFTypeRef?
                if AXUIElementCopyParameterizedAttributeValue(focused, kAXBoundsForRangeParameterizedAttribute as CFString, range, &rawBounds) == .success,
                   let rawBounds, CFGetTypeID(rawBounds) == AXValueGetTypeID() {
                    var rect = CGRect.zero
                    if AXValueGetValue(unsafeBitCast(rawBounds, to: AXValue.self), .cgRect, &rect), rect.width > 0, rect.height > 0 {
                        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
                        bounds = CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
                    }
                }
            }
        }
        return SelectionSnapshot(text: text, appID: app.processIdentifier, appName: app.localizedName ?? "当前应用",
                                 canWrite: writable && session?.canReplaceSelection == true && session?.selectedText == text,
                                 writeSession: session, bounds: bounds,
                                 readOnlyNote: writable && session?.canReplaceSelection != true ? "无法核验原选区，请复制译文后在输入框中使用。" : nil)
    }
    private static func string(_ element: AXUIElement, _ key: String) -> String? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, key as CFString, &value)
        return value as? String
    }
}

enum SelectionAction: String, CaseIterable, Identifiable {
    case translate = "翻译", explain = "解释", summarize = "总结", copy = "复制", polish = "润色", replace = "替换"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .translate: return "character.bubble"
        case .explain: return "questionmark.circle"
        case .summarize: return "text.alignleft"
        case .copy: return "doc.on.doc"
        case .polish: return "sparkles"
        case .replace: return "arrow.triangle.2.circlepath"
        }
    }
    var resultLabel: String {
        switch self {
        case .translate, .replace: return self == .replace ? "替换预览" : "译文"
        case .explain: return "解释"
        case .summarize: return "选段总结"
        case .polish: return "润色结果"
        case .copy: return "原文"
        }
    }
    var canReplace: Bool { self == .translate || self == .replace || self == .polish }
    static func available(editable: Bool) -> [SelectionAction] {
        editable ? [.translate, .explain, .summarize, .polish, .replace, .copy] : [.translate, .explain, .summarize, .copy]
    }
}

/// Pure gesture filtering keeps ordinary clicks/typing from reopening a stale selection.
enum SelectionGesture {
    static func isMouseSelection(start: CGPoint?, end: CGPoint, clickCount: Int) -> Bool {
        if clickCount >= 2 { return true }
        guard let start else { return false }
        return hypot(end.x - start.x, end.y - start.y) >= 4
    }
    static func isKeyboardSelection(key: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        if key == 0, modifiers.contains(.command) { return true } // Cmd+A
        return modifiers.contains(.shift) && [123, 124, 125, 126, 115, 119, 116, 121].contains(key)
    }
}
