import AppKit
import ApplicationServices

@MainActor
protocol SelectionWritingSession: AnyObject {
    var targetDescription: String { get }
    var insertionTitle: String { get }
    var hasAttemptedWrite: Bool { get }
    func write(_ text: String, mode: WriteBackSession.Mode) async throws
}

extension SelectionWritingSession {
    var hasAttemptedWrite: Bool { (self as? OfficeEditSession)?.consumed ?? false }
}

/// Identity is the actual host window plus its document title, never a filename search result.
@MainActor
struct OfficeDocumentIdentity {
    let app: NSRunningApplication
    let window: AXUIElement
    let title: String
    let documentURL: String?
    var isWPS: Bool { app.bundleIdentifier == "com.kingsoft.wpsoffice.mac" }
    var isWriter: Bool { ["docx", "doc", "wps", "rtf"].contains(fileExtension) }
    var fileExtension: String { Self.fileExtension(in: title) }
    static func fileExtension(in title: String) -> String {
        let pattern = #"\.(docx|xlsx|pptx|doc|xls|ppt|wps|rtf)(?=\s*(?:[-—–]\s*(?:WPS(?: Office)?|Microsoft (?:Word|Excel|PowerPoint)))?\s*\*?\s*$)"#
        guard let range = title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return "" }
        return String(title[range].dropFirst()).lowercased()
    }
    static func capture(_ app: NSRunningApplication) -> Self? {
        guard DocumentCapture.officeBundleIDs.contains(app.bundleIdentifier ?? ""), Permissions.accessibilityGranted else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let window = unsafeBitCast(raw, to: AXUIElement.self)
        let title = AXText.string(window, kAXTitleAttribute) ?? ""
        guard !title.isEmpty, title != "首页", title != "打开文件" else { return nil }
        return Self(app: app, window: window, title: title, documentURL: AXText.string(window, kAXDocumentAttribute))
    }
    func matchesCurrent() -> Bool {
        guard !app.isTerminated, let current = Self.capture(app) else { return false }
        return CFEqual(window, current.window) && title == current.title && documentURL == current.documentURL
    }
    var quartzFrame: CGRect? { AXText.frame(window) }
}

enum AXText {
    static func string(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value as? String
    }
    static func frame(_ element: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &p)
        AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &s)
        guard let p, let s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(p, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

/// Any external input invalidates a clipboard-backed selection. Our own tagged events do not.
@MainActor
final class OfficeInteractionState {
    static let shared = OfficeInteractionState()
    static let eventTag: Int64 = 0x4c494e474f
    private(set) var revision: UInt64 = 0
    private var monitor: Any?
    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel, .magnify]) { event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Self.eventTag else { return }
            Task { @MainActor in self.revision &+= 1 }
        }
    }
    static func isOwnEvent(_ event: NSEvent) -> Bool { event.cgEvent?.getIntegerValueField(.eventSourceUserData) == eventTag }
}

@MainActor
final class OfficeClipboardBridge {
    static let shared = OfficeClipboardBridge()
    private var busy = false
    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
    }
    /// WPS omits the final paragraph mark from plain text. Its RTF distinguishes a
    /// selected paragraph from an inline phrase, so writes must retain this boundary.
    static func writerText(from board: NSPasteboard, matching plain: String) -> String? {
        let types: [NSPasteboard.PasteboardType] = [.rtf, .init("com.trolltech.anymime.text--rtf")]
        for type in types {
            guard let data = board.data(forType: type), data.count <= 2_000_000,
                  let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string else { continue }
            let text = normalized(rich)
            if text.trimmingCharacters(in: .newlines) == normalized(plain).trimmingCharacters(in: .newlines) { return text }
        }
        return nil
    }
    static func replacementText(_ text: String, preservingEdgesOf source: String) -> String {
        let text = normalized(text), source = normalized(source)
        let leading = max(0, source.prefix(while: { $0 == "\n" }).count - text.prefix(while: { $0 == "\n" }).count)
        let trailing = max(0, source.reversed().prefix(while: { $0 == "\n" }).count - text.reversed().prefix(while: { $0 == "\n" }).count)
        return String(repeating: "\n", count: leading) + text + String(repeating: "\n", count: trailing)
    }
    static func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.setIntegerValueField(.eventSourceUserData, value: OfficeInteractionState.eventTag)
            event?.post(tap: .cghidEventTap)
        }
    }
    func withClipboard<T>(_ action: (NSPasteboard, inout Int) async throws -> T) async throws -> T {
        guard !busy else { throw CaptureError.providerUnavailable("正在处理另一个选区，请稍后再试。") }
        busy = true
        let board = NSPasteboard.general
        let saved = (board.pasteboardItems ?? []).map { item in item.types.compactMap { type in item.data(forType: type).map { (type, $0) } } }
        var owned = board.changeCount
        defer {
            if board.changeCount == owned {
                board.clearContents()
                board.writeObjects(saved.map { entries in
                    let item = NSPasteboardItem(); entries.forEach { item.setData($0.1, forType: $0.0) }; return item
                })
            }
            busy = false
        }
        return try await action(board, &owned)
    }
    func copySelection(document: OfficeDocumentIdentity, revision: UInt64, board: NSPasteboard, owned: inout Int) async throws -> String {
        try validate(document, revision: revision)
        board.clearContents(); owned = board.changeCount
        Self.key(8, flags: .maskCommand)
        for _ in 0..<30 {
            try await Task.sleep(nanoseconds: 40_000_000)
            try validate(document, revision: revision)
            if board.changeCount != owned {
                owned = board.changeCount
                guard let text = board.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                return document.isWriter ? Self.writerText(from: board, matching: text) ?? Self.normalized(text) : Self.normalized(text)
            }
        }
        throw CaptureError.providerUnavailable("没有读取到文字选区。请在文档正文中选中文字后，再点击翻译。")
    }
    func validate(_ document: OfficeDocumentIdentity, revision: UInt64) throws {
        guard document.matchesCurrent(), NSWorkspace.shared.frontmostApplication?.processIdentifier == document.app.processIdentifier,
              OfficeInteractionState.shared.revision == revision else {
            throw CaptureError.providerUnavailable("文档或选区已变化，请重新选择文字。")
        }
    }
}

/// WPS Writer's native selection is retained while the nonactivating card previews the result.
/// No disk rewrite and no click-coordinate writeback is used.
@MainActor
final class OfficeEditSession: SelectionWritingSession {
    let document: OfficeDocumentIdentity
    let source: String
    let revision: UInt64
    private(set) var consumed = false
    var targetDescription: String { document.title + " · 原选区" }
    var insertionTitle: String { "插入到选区后" }
    init(document: OfficeDocumentIdentity, source: String, revision: UInt64) {
        self.document = document; self.source = source; self.revision = revision
    }
    static func candidate(app: NSRunningApplication) -> SelectionSnapshot? {
        OfficeInteractionState.shared.install()
        guard let document = OfficeDocumentIdentity.capture(app), document.isWPS, !document.fileExtension.isEmpty else { return nil }
        // Never copy text from a ribbon search/font field as if it were document content.
        var focused: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute as CFString, &focused)
        if let focused, CFGetTypeID(focused) == AXUIElementGetTypeID(),
           let role = AXText.string(unsafeBitCast(focused, to: AXUIElement.self), kAXRoleAttribute),
           ["AXTextField", "AXSearchField", "AXComboBox", "AXSecureTextField"].contains(role) { return nil }
        return SelectionSnapshot(text: "", appID: app.processIdentifier, appName: "WPS", canWrite: false, writeSession: nil, bounds: nil,
            officeCandidate: Self(document: document, source: "", revision: OfficeInteractionState.shared.revision))
    }
    func capture() async throws -> SelectionSnapshot {
        document.app.activate()
        try await Task.sleep(nanoseconds: 160_000_000)
        let bridge = OfficeClipboardBridge.shared
        let (text, boundarySafe) = try await bridge.withClipboard { board, owned in
            let text = try await bridge.copySelection(document: document, revision: revision, board: board, owned: &owned)
            return (text, document.isWriter && OfficeClipboardBridge.writerText(from: board, matching: text) != nil)
        }
        guard text.count <= 12_000 else { throw CaptureError.providerUnavailable("选区较长，请缩小到 12000 字以内。整份文件可使用「导出整份译本」。") }
        let session = Self(document: document, source: text, revision: revision)
        return SelectionSnapshot(text: text, appID: document.app.processIdentifier, appName: "WPS", canWrite: boundarySafe && text.count <= 2000,
            writeSession: boundarySafe ? session : nil, bounds: nil, targetDescription: session.targetDescription,
            readOnlyNote: !boundarySafe ? "当前选区仅支持预览和复制，暂不支持直接写回。" : text.count > 2000 ? "选区超过 2000 字，请缩小选区后再替换或插入。" : nil)
    }
    func write(_ text: String, mode: WriteBackSession.Mode) async throws {
        let text = OfficeClipboardBridge.normalized(text)
        guard !consumed, document.isWriter, source.count <= 2000, mode != .replaceInput,
              !text.isEmpty, text.count <= 2000 else { throw CaptureError.providerUnavailable("此选区暂不支持直接写回，请复制译文；WPS 文字单次写回最多 2000 字。") }
        let bridge = OfficeClipboardBridge.shared
        document.app.activate()
        try await Task.sleep(nanoseconds: 160_000_000)
        try await bridge.withClipboard { board, owned in
            let current = try await bridge.copySelection(document: document, revision: revision, board: board, owned: &owned)
            guard current == source else { throw CaptureError.providerUnavailable("原选区已变化，已停止写回。请重新选中文字。") }
            guard OfficeClipboardBridge.writerText(from: board, matching: current) != nil else {
                throw CaptureError.providerUnavailable("无法确认选区的段落边界，已停止写回。请复制译文后在 WPS 使用。")
            }
            let inserted = mode == .insertAfterSelection ? (source.hasSuffix("\n") ? text + "\n" : "\n" + text)
                : OfficeClipboardBridge.replacementText(text, preservingEdgesOf: source)
            if mode == .insertAfterSelection { OfficeClipboardBridge.key(124); try await Task.sleep(nanoseconds: 60_000_000) }
            try bridge.validate(document, revision: revision)
            board.clearContents(); board.setString(inserted, forType: .string); owned = board.changeCount
            consumed = true
            OfficeClipboardBridge.key(9, flags: .maskCommand)
            try await Task.sleep(nanoseconds: 250_000_000)
            // Select only the newly pasted characters and read them back. Any user input aborts verification.
            for _ in inserted {
                try bridge.validate(document, revision: revision)
                OfficeClipboardBridge.key(123, flags: .maskShift)
                try await Task.sleep(nanoseconds: 4_000_000)
            }
            let verified = try await bridge.copySelection(document: document, revision: revision, board: board, owned: &owned)
            guard verified == OfficeClipboardBridge.normalized(inserted) else {
                throw CaptureError.providerUnavailable("已发送粘贴，但未能核实写入结果。请在 WPS 检查；可按 ⌘Z 撤销，勿重复写入。")
            }
            OfficeClipboardBridge.key(124)
        }
    }
}
