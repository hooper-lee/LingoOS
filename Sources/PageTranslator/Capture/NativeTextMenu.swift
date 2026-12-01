import AppKit

/// Uses the host's standard editing action without sending global keyboard shortcuts.
enum NativeTextMenu {
    enum Action: String { case copy, paste, selectAll
        var key: String {
            switch self {
            case .copy: return "c"
            case .paste: return "v"
            case .selectAll: return "a"
            }
        }
    }

    static func item(_ action: Action, in app: NSRunningApplication) -> AXUIElement? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXMenuBarAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        var queue: [(AXUIElement, Int)] = [(unsafeBitCast(raw, to: AXUIElement.self), 0)]
        var visited = 0
        while !queue.isEmpty, visited < 300 {
            let (item, depth) = queue.removeFirst()
            visited += 1
            if AXText.string(item, kAXRoleAttribute) == kAXMenuItemRole {
                var modifiers: CFTypeRef?, enabled: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXMenuItemCmdModifiersAttribute as CFString, &modifiers)
                AXUIElementCopyAttributeValue(item, kAXEnabledAttribute as CFString, &enabled)
                if matches(action, identifier: AXText.string(item, kAXIdentifierAttribute),
                           key: AXText.string(item, kAXMenuItemCmdCharAttribute),
                           modifiers: (modifiers as? NSNumber)?.intValue),
                   (enabled as? NSNumber)?.boolValue == true { return item }
            }
            if depth < 4 {
                var children: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXChildrenAttribute as CFString, &children)
                for child in (children as? [AXUIElement]) ?? [] { queue.append((child, depth + 1)) }
            }
        }
        return nil
    }

    static func matches(_ action: Action, identifier: String?, key: String?, modifiers: Int?) -> Bool {
        identifier == action.rawValue + ":" || (key?.lowercased() == action.key && modifiers == 0)
    }
}
