import Foundation
import AppKit
import ApplicationServices

/// Generic capture path: walks the Accessibility tree of the frontmost window.
///
/// Works for *any* app that exposes AX (Safari, Preview, Word, VS Code, WeChat, …) without
/// needing per-app integration. Structure is coarser than the DOM path — we reconstruct
/// paragraph-ish blocks by flushing a buffer whenever a block-level container is entered.
struct AccessibilityCapture: Sendable {

    private static let maxVisited = 30_000
    private static let messagingTimeout: Float = 2.0

    /// Roles whose own value/title is human-readable text.
    // Plain string literals on purpose: not every AX role constant is exposed to Swift,
    // and the values are part of a stable public contract.
    private static let textRoles: Set<String> = [
        "AXStaticText", "AXTextArea", "AXTextField", "AXSearchField",
        "AXButton", "AXLink", "AXMenuItem", "AXTab", "AXCheckBox",
        "AXRadioButton", "AXPopUpButton", "AXCell", "AXHeaderCell",
    ]

    /// Roles that mark a paragraph/block boundary.
    private static let blockRoles: Set<String> = [
        "AXGroup", "AXWebArea", "AXScrollArea", "AXList", "AXTable",
        "AXRow", "AXOutline", "AXToolbar", "AXWindow", "AXSheet",
        "AXSplitGroup", "AXLayoutArea", "AXLayoutItem", "AXColumn", "AXSection",
        "AXTabGroup", "AXDisclosureTriangle",
    ]

    /// Roles we never descend into.
    private static let skipRoles: Set<String> = [
        "AXImage", "AXProgressIndicator", "AXScrollBar", "AXSlider",
        "AXGrowArea", "AXIncrementor", "AXRelevanceIndicator",
    ]

    func capture(maxBlocks: Int) async throws -> CapturedPage {
        guard Permissions.accessibilityGranted else {
            throw CaptureError.permissionMissing("""
            需要「辅助功能」权限才能读取其他 App 的内容。
            请在 系统设置 → 隐私与安全性 → 辅助功能 中勾选 LingoOS。

            如果列表里已经勾选了却仍看到这条提示：权限对「正在运行的进程」不会即时生效，
            请完全退出 LingoOS（菜单栏图标 → 退出）再重新打开。
            """)
        }
        guard let app = AppleScriptRunner.frontmostApp() else { throw CaptureError.noTarget }

        let pid = app.processIdentifier
        let appName = app.localizedName ?? "未知应用"
        let bundleID = app.bundleIdentifier ?? ""

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CapturedPage, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let page = try Self.runSync(pid: pid, appName: appName, bundleID: bundleID, maxBlocks: maxBlocks)
                    cont.resume(returning: page)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Synchronous AX walk (runs on a background queue)

    private final class State {
        var visited = 0
        var blocks: [String] = []
        var buffer: [String] = []
        var maxBlocks: Int
        var windowTitle: String = ""
        var url: String?
        init(maxBlocks: Int) { self.maxBlocks = maxBlocks }

        func flush() {
            guard !buffer.isEmpty else { return }
            let joined = buffer.joined(separator: " ")
                .replacingOccurrences(of: "\u{00a0}", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            buffer.removeAll()
            guard joined.count >= 2 else { return }
            if blocks.last == joined { return }
            if blocks.count < maxBlocks { blocks.append(joined) }
        }
    }

    private static func runSync(pid: pid_t, appName: String, bundleID: String, maxBlocks: Int) throws -> CapturedPage {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, messagingTimeout)

        let window = focusedWindow(of: appElement)
        let state = State(maxBlocks: maxBlocks)

        if let window {
            state.windowTitle = stringValue(window, kAXTitleAttribute) ?? ""
            walk(window, depth: 0, state: state)
        } else {
            // No window concept (e.g. menu-bar-only apps): walk the whole app element.
            walk(appElement, depth: 0, state: state)
        }
        state.flush()

        guard !state.blocks.isEmpty else {
            throw CaptureError.emptyContent(appName)
        }

        var blocks: [CapturedBlock] = []
        blocks.reserveCapacity(state.blocks.count)
        for (i, t) in state.blocks.enumerated() { blocks.append(CapturedBlock(id: i, text: t)) }

        return CapturedPage(
            kind: .accessibility,
            appName: appName,
            appBundleID: bundleID,
            title: state.windowTitle,
            url: state.url,
            blocks: blocks,
            partial: true
        )
    }

    /// `as?` on a CoreFoundation type is a no-op that always "succeeds", so check the type ID.
    private static func toElement(_ value: AnyObject?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private static func focusedWindow(of app: AXUIElement) -> AXUIElement? {
        if let focused = toElement(attribute(app, kAXFocusedWindowAttribute)) { return focused }
        if let windows = attribute(app, kAXWindowsAttribute) as? [AnyObject] {
            for w in windows { if let el = toElement(w) { return el } }
        }
        return nil
    }

    private static func walk(_ element: AXUIElement, depth: Int, state: State) {
        guard depth < 60, state.visited < maxVisited, state.blocks.count < state.maxBlocks else { return }
        state.visited += 1

        let role = stringValue(element, kAXRoleAttribute) ?? ""

        if skipRoles.contains(role) { return }

        if role == "AXWebArea" {
            if state.url == nil, let raw = attribute(element, "AXURL") {
                state.url = urlString(from: raw)
            }
        }

        let isBlock = blockRoles.contains(role)
        if isBlock { state.flush() }

        if textRoles.contains(role) {
            if let value = stringValue(element, kAXValueAttribute), !value.isEmpty {
                state.buffer.append(value)
            } else if let title = stringValue(element, kAXTitleAttribute), !title.isEmpty {
                state.buffer.append(title)
            }
            if state.buffer.joined().count > 600 { state.flush() }
        }

        guard let children = attribute(element, kAXChildrenAttribute) as? [AnyObject] else {
            if isBlock { state.flush() }
            return
        }
        for child in children {
            guard let childElement = toElement(child) else { continue }
            walk(childElement, depth: depth + 1, state: state)
            if state.blocks.count >= state.maxBlocks { break }
        }
        if isBlock { state.flush() }
    }

    // MARK: - AX attribute plumbing

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        let result = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return result == .success ? value : nil
    }

    private static func stringValue(_ element: AXUIElement, _ name: String) -> String? {
        guard let value = attribute(element, name) else { return nil }
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    private static func urlString(from value: AnyObject) -> String? {
        if let s = value as? String { return s }
        if CFGetTypeID(value) == CFURLGetTypeID() {
            return (unsafeBitCast(value, to: CFURL.self) as URL).absoluteString
        }
        return nil
    }

    // MARK: - Window geometry (also used by the OCR path)

    /// On-screen rect of the frontmost app's key window, in global display coordinates
    /// (top-left origin, points).
    static func frontWindowRect() -> CGRect? {
        guard let app = AppleScriptRunner.frontmostApp() else { return nil }
        let pid = app.processIdentifier

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }

        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid else { continue }
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary else { continue }
            var rect = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(boundsDict as CFDictionary, &rect) else { continue }
            if rect.width > 40 && rect.height > 40 { return rect }
        }
        return nil
    }
}
