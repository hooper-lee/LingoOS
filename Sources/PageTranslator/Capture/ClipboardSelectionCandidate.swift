import AppKit

/// A selection gesture plus an enabled Copy command is enough to offer actions in Qt apps.
/// Text is read only after the user clicks an action, never while probing the selection.
@MainActor
final class ClipboardSelectionCandidate {
    let app: NSRunningApplication
    let window: AXUIElement
    let title: String
    let revision: UInt64

    static func supports(_ bundleID: String?) -> Bool { bundleID == "com.tencent.xinWeChat" }

    init(app: NSRunningApplication, window: AXUIElement, title: String, revision: UInt64) {
        self.app = app; self.window = window; self.title = title; self.revision = revision
    }

    static func candidate(app: NSRunningApplication) -> SelectionSnapshot? {
        guard supports(app.bundleIdentifier), Permissions.accessibilityGranted,
              !app.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
              let window = focusedWindow(app), NativeTextMenu.item(.copy, in: app) != nil else { return nil }
        var raw: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute as CFString, &raw)
        if let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() {
            let focused = unsafeBitCast(raw, to: AXUIElement.self)
            guard AXText.string(focused, kAXRoleAttribute) != "AXSecureTextField",
                  AXText.string(focused, kAXSubroleAttribute) != "AXSecureTextField" else { return nil }
        }
        let candidate = Self(app: app, window: window, title: AXText.string(window, kAXTitleAttribute) ?? "",
                             revision: OfficeInteractionState.shared.revision)
        return SelectionSnapshot(text: "", appID: app.processIdentifier, appName: app.localizedName ?? "微信",
            canWrite: false, writeSession: nil, bounds: nil, clipboardCandidate: candidate)
    }

    func capture() async throws -> SelectionSnapshot {
        try Task.checkCancellation()
        try validate()
        let text = try await OfficeClipboardBridge.shared.withClipboard { board, owned in
            try await Self.readSelection(board: board, owned: &owned, validate: validate) {
                guard let copy = NativeTextMenu.item(.copy, in: app),
                      AXUIElementPerformAction(copy, kAXPressAction as CFString) == .success else {
                    throw CaptureError.providerUnavailable("微信没有提供可用的复制选区，请重新选中文字。")
                }
            }
        }
        try Task.checkCancellation()
        try validate()
        return SelectionSnapshot(text: text, appID: app.processIdentifier, appName: app.localizedName ?? "微信",
            canWrite: false, writeSession: nil, bounds: nil, targetDescription: "微信 · 选中文字",
            readOnlyNote: "可翻译、解释和复制；聊天消息不提供直接替换。")
    }

    private func validate() throws {
        guard !app.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
              OfficeInteractionState.shared.revision == revision,
              let current = Self.focusedWindow(app), CFEqual(current, window),
              (AXText.string(current, kAXTitleAttribute) ?? "") == title else {
            throw CaptureError.providerUnavailable("微信窗口或选区已改变，请重新选中文字。")
        }
    }

    static func focusedWindow(_ app: NSRunningApplication) -> AXUIElement? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(raw, to: AXUIElement.self)
    }

    static func readSelection(board: NSPasteboard, owned: inout Int, validate: () throws -> Void,
                              copy: () throws -> Void) async throws -> String {
        try Task.checkCancellation()
        try validate()
        board.clearContents(); owned = board.changeCount
        let baseline = owned
        try copy()
        for _ in 0..<24 {
            // Finish ownership accounting even if the user closes the toolbar mid-copy,
            // so the bridge can restore the original clipboard before cancellation exits.
            await withCheckedContinuation { continuation in
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) { continuation.resume() }
            }
            try validate()
            guard board.changeCount != baseline else { continue }
            owned = board.changeCount
            try Task.checkCancellation()
            guard let text = board.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CaptureError.providerUnavailable("当前复制的不是文字，请选中消息里的文字后再试。")
            }
            guard text.count <= 12_000 else { throw CaptureError.providerUnavailable("选中文字较长，请缩小到 12000 字以内。") }
            return text
        }
        throw CaptureError.providerUnavailable("未读取到微信选中文字，请重新划选后点击翻译。")
    }
}
