import AppKit
import ApplicationServices

/// Captures an exact input and selection, then verifies native paste against a full-text plan.
@MainActor
final class WriteBackSession: SelectionWritingSession {
    var targetDescription: String { "原选区" }
    var insertionTitle: String { "保留原文并插入" }
    enum Mode { case replaceSelection, insertAfterSelection, replaceInput }
    let app: NSRunningApplication
    let element: AXUIElement
    let originalValue: String?
    let selectedText: String?
    let selection: CFRange?
    private(set) var hasAttemptedWrite = false
    private var writing = false

    var canReplaceSelection: Bool {
        guard let originalValue else { return false }
        return (try? WriteBackPlan(original: originalValue, selectedText: selectedText, selection: selection,
                                   text: "LingoOS", mode: .replaceSelection)) != nil
    }

    init?(app capturedApp: NSRunningApplication? = nil) {
        guard Permissions.accessibilityGranted, let app = capturedApp ?? AppleScriptRunner.frontmostApp() else { return nil }
        var raw: CFTypeRef?
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        guard AXUIElementCopyAttributeValue(ax, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        self.app = app
        element = unsafeBitCast(raw, to: AXUIElement.self)
        guard Self.string(element, kAXRoleAttribute) != "AXSecureTextField",
              Self.string(element, kAXSubroleAttribute) != "AXSecureTextField" else { return nil }
        originalValue = Self.string(element, kAXValueAttribute)
        selectedText = Self.string(element, kAXSelectedTextAttribute)
        selection = Self.range(element)
    }

    func write(_ text: String, mode: Mode) async throws {
        guard !writing, !hasAttemptedWrite else { throw failure("本次写入已发送，请先检查原输入框，勿重复写入。") }
        guard !app.isTerminated else { throw failure("原应用已关闭，未写入。") }
        guard let originalValue else { throw failure("无法核验这个输入框的完整内容，请复制译文。") }
        let plan = try WriteBackPlan(original: originalValue, selectedText: selectedText, selection: selection, text: text, mode: mode)
        try validateOriginal(mode: mode)
        writing = true
        defer { writing = false }
        app.activate()
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        try await Task.sleep(nanoseconds: 180_000_000)
        guard isFocused else { throw failure("无法恢复原输入框的焦点，未写入。") }
        try validateOriginal(mode: mode)
        var range = CFRange(location: plan.range.location, length: plan.range.length)
        guard let value = AXValueCreate(.cfRange, &range),
              AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success else {
            throw failure("该输入框不支持恢复文字选区，请复制译文。")
        }
        // Rich editors can acknowledge AX setters while leaving the DOM selection collapsed.
        for _ in 0..<12 {
            if plan.matches(range: Self.range(element), selectedText: Self.string(element, kAXSelectedTextAttribute), original: originalValue) { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        try verifyReady(plan: plan, original: originalValue)
        try await OfficeClipboardBridge.shared.withClipboard { board, owned in
            board.clearContents()
            guard board.setString(plan.payload, forType: .string) else { throw failure("无法准备译文，未写入。") }
            owned = board.changeCount
            try verifyReady(plan: plan, original: originalValue)
            // Dispatch the host's Paste menu action once. Global synthetic shortcuts can
            // be intercepted/replayed by keyboard utilities; AXSelectedText can append.
            guard let paste = NativeTextMenu.item(.paste, in: app) else {
                throw failure("未找到原应用的粘贴操作，未写入。请复制译文后手动粘贴。")
            }
            try verifyReady(plan: plan, original: originalValue)
            hasAttemptedWrite = true
            guard AXUIElementPerformAction(paste, kAXPressAction as CFString) == .success else {
                throw failure("原应用未确认粘贴操作，请检查原输入框，勿重复写入。")
            }
            for _ in 0..<30 {
                try await Task.sleep(nanoseconds: 50_000_000)
                guard isFocused else { throw failure("写入后焦点已改变，无法核验结果。") }
                if Self.string(element, kAXValueAttribute) == plan.expectedValue { return }
            }
            throw failure("写入后的内容与预期不一致，未确认成功。请检查原输入框，可按 ⌘Z 撤销。")
        }
    }

    private func validateOriginal(mode: Mode) throws {
        guard Self.string(element, kAXValueAttribute) == originalValue else {
            throw failure("输入内容已改变，请重新选择或翻译后再写回。")
        }
        if mode != .replaceInput {
            let current = Self.range(element)
            guard current?.location == selection?.location, current?.length == selection?.length,
                  Self.string(element, kAXSelectedTextAttribute) == selectedText else {
                throw failure("原文字选区已改变，请重新选中后再替换。")
            }
        }
    }

    private func verifyReady(plan: WriteBackPlan, original: String) throws {
        guard isFocused, Self.string(element, kAXValueAttribute) == original,
              plan.matches(range: Self.range(element), selectedText: Self.string(element, kAXSelectedTextAttribute), original: original) else {
            throw failure("未能恢复原文字选区，已停止写入，避免把替换变成追加。请重新选中文字。")
        }
    }

    private var isFocused: Bool {
        guard !app.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return false }
        var focused: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute as CFString, &focused)
        return focused.map { CFEqual($0, element) } ?? false
    }

    private static func range(_ element: AXUIElement) -> CFRange? {
        var raw: CFTypeRef?, range = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID(),
              AXValueGetValue(unsafeBitCast(raw, to: AXValue.self), .cfRange, &range) else { return nil }
        return range
    }

    private static func string(_ element: AXUIElement, _ key: String) -> String? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, key as CFString, &value)
        return value as? String
    }
    private func failure(_ message: String) -> Error { CaptureError.providerUnavailable(message) }
}
