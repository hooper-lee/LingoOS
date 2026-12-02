import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

private final class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Manages the floating clipboard history panel, keyboard navigation, and direct pasteback.
@MainActor
final class ClipboardHistoryController: NSObject {
    static let shared = ClipboardHistoryController()

    private let store = ClipboardHistoryStore.shared
    private let ui = ClipboardHistoryUIState()
    private var panel: ClipboardPanel?
    private var previousApp: NSRunningApplication?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    private static let panelSize = NSSize(width: 404, height: 612)

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        let items = currentVisibleItems()
        if ui.selectedItemID == nil || !items.contains(where: { $0.id == ui.selectedItemID }) {
            ui.selectedItemID = items.first?.id
        }

        let panel = ensurePanel()
        positionNearMouse(panel)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installMonitors()
    }

    func hide() {
        removeMonitors()
        ui.showingAddCategory = false
        ui.showingShortcuts = false
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> ClipboardPanel {
        if let panel { return panel }

        let panel = ClipboardPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "LingoOS 剪贴板历史"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false

        let view = ClipboardHistoryView(
            store: store,
            ui: ui,
            onPaste: { [weak self] item in self?.paste(item) },
            onCopyOnly: { [weak self] item in self?.copyOnly(item) },
            onTranslate: { [weak self] item in self?.translate(item) },
            onExtractOCR: { [weak self] item in self?.extractOCR(item) },
            onSendToAI: { [weak self] item in self?.sendToAI(item) },
            onOpenSettings: { [weak self] in
                if self?.ui.isPinned != true { self?.hide() }
                AppState.shared.settingsTab = .hotkeys
                MainWindowController.shared.show(pane: .settings)
            }
        )
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        panel.contentViewController = host
        self.panel = panel

        Publishers.CombineLatest3(ui.$selectedCategoryID, ui.$typeFilter, ui.$searchQuery)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                guard let self else { return }
                let items = self.currentVisibleItems()
                if self.ui.selectedItemID == nil || !items.contains(where: { $0.id == self.ui.selectedItemID }) {
                    self.ui.selectedItemID = items.first?.id
                }
            }
            .store(in: &cancellables)

        return panel
    }

    private func currentVisibleItems() -> [ClipboardItem] {
        store.filteredItems(
            categoryID: ui.selectedCategoryID,
            typeFilter: ui.typeFilter,
            query: ui.searchQuery
        )
    }

    private func positionNearMouse(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }

        let size = Self.panelSize
        let x = min(max(visible.minX + 12, mouse.x - size.width * 0.35), max(visible.minX + 12, visible.maxX - size.width - 12))
        let y = min(max(visible.minY + 12, mouse.y - size.height * 0.72), max(visible.minY + 12, visible.maxY - size.height - 12))
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
    }

    // MARK: - Actions

    private func paste(_ item: ClipboardItem) {
        store.copyToPasteboard(item)
        let targetApp = previousApp
        if !ui.isPinned {
            hide()
        }
        guard let targetApp, targetApp.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        targetApp.activate()
        guard Permissions.accessibilityGranted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            Self.sendCommandV()
        }
    }

    private func copyOnly(_ item: ClipboardItem) {
        store.copyToPasteboard(item)
        if !ui.isPinned {
            hide()
        }
    }

    private func translate(_ item: ClipboardItem) {
        let anchor = panel?.frame ?? NSRect(x: 360, y: 360, width: 380, height: 220)
        if !ui.isPinned { hide() }
        if item.kind == .image, let cgImage = store.cgImage(for: item) {
            RegionOCRController.shared.runOCROnImage(cgImage, at: anchor, mode: .translate)
        } else {
            SelectionCardController.shared.translateText(item.text, sourceLabel: "剪贴板")
        }
    }

    private func extractOCR(_ item: ClipboardItem) {
        guard item.kind == .image, let cgImage = store.cgImage(for: item) else { return }
        let anchor = panel?.frame ?? NSRect(x: 360, y: 360, width: 380, height: 220)
        if !ui.isPinned { hide() }
        RegionOCRController.shared.runOCROnImage(cgImage, at: anchor, mode: .extractOnly)
    }

    private func sendToAI(_ item: ClipboardItem) {
        if !ui.isPinned { hide() }
        let ai = AIAssistantModel.shared
        if item.kind == .image, let cgImage = store.cgImage(for: item) {
            RegionOCRController.shared.sendImageToAI(cgImage)
            return
        }
        ai.subject = item.text
        MainWindowController.shared.show(pane: .ai)
    }

    private static func sendCommandV() {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    // MARK: - Outside Click & Keyboard Monitors

    private func installMonitors() {
        removeMonitors()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isVisible, !self.ui.isPinned else { return }
                self.hide()
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, self.isVisible else { return event }
            if event.type == .keyDown {
                return self.handleKeyDown(event)
            }
            let level = event.window?.level.rawValue ?? 0
            if !self.ui.isPinned, event.window !== self.panel, level < NSWindow.Level.popUpMenu.rawValue {
                self.hide()
            }
            return event
        }
    }

    private func removeMonitors() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard event.window === panel else { return event }
        if ui.showingAddCategory {
            if event.keyCode == UInt16(kVK_Escape) {
                ui.showingAddCategory = false
                return nil
            }
            return event
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let items = currentVisibleItems()
        let selectedItem = items.first(where: { $0.id == ui.selectedItemID }) ?? items.first

        switch Int(event.keyCode) {
        case kVK_Escape:
            hide()
            return nil

        case kVK_DownArrow:
            guard !items.isEmpty else { return nil }
            if let current = ui.selectedItemID, let idx = items.firstIndex(where: { $0.id == current }) {
                ui.selectedItemID = items[min(idx + 1, items.count - 1)].id
            } else {
                ui.selectedItemID = items.first?.id
            }
            return nil

        case kVK_UpArrow:
            guard !items.isEmpty else { return nil }
            if let current = ui.selectedItemID, let idx = items.firstIndex(where: { $0.id == current }) {
                ui.selectedItemID = items[max(idx - 1, 0)].id
            } else {
                ui.selectedItemID = items.first?.id
            }
            return nil

        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let selectedItem {
                paste(selectedItem)
                return nil
            }

        case kVK_Delete, kVK_ForwardDelete:
            if flags.contains(.command) || ui.searchQuery.isEmpty, let selectedItem {
                let nextIdx = items.firstIndex(where: { $0.id == selectedItem.id }).map { min($0 + 1, max(0, items.count - 2)) }
                store.deleteItem(id: selectedItem.id)
                let remaining = currentVisibleItems()
                ui.selectedItemID = nextIdx.flatMap { $0 < remaining.count ? remaining[$0].id : remaining.last?.id }
                return nil
            }

        default:
            break
        }

        if flags == .command, let ch = event.charactersIgnoringModifiers?.lowercased() {
            if ch == "c", let selectedItem {
                copyOnly(selectedItem)
                return nil
            }
            if ch == "t", let selectedItem {
                translate(selectedItem)
                return nil
            }
            if let num = Int(ch), (1...9).contains(num), num - 1 < store.categories.count {
                ui.selectedCategoryID = store.categories[num - 1].id
                return nil
            }
        }

        return event
    }
}
