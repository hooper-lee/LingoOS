import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {

    static weak var shared: AppDelegate?

    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var popoverGlobalMonitor: Any?
    private var popoverLocalMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    var isMenuShown: Bool { popover.isShown }

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        NSApp.setActivationPolicy(.regular)
        LastActiveAppTracker.shared.start()
        TargetMonitor.shared.start()
        BridgeWindowController.shared.install()
        installStatusBarItem()
        installMainMenu()
        installHotkeys()
        observeSettings()

        CapsuleController.shared.install()
        SelectionToolbarController.shared.install()
        QuickTriggerMonitor.shared.install()

        MainWindowController.shared.show(pane: .home)
        if !AppSettings.shared.hasCompletedOnboarding {
            AppState.shared.showOnboarding = true
        }
        WebSessionWatcher.shared.startMonitoring()

    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindowController.shared.show(pane: .home)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        removePopoverDismissMonitors()
        HotkeyCenter.shared.unregisterAll()
        SelectionToolbarController.shared.stop()
        QuickTriggerMonitor.shared.stop()
    }

    /// The capsule and the main window are both optional surfaces; never quit when they close.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - Status bar item (replaces the old MenuBarExtra popover)

    private func installStatusBarItem() {
        popover.delegate = self
        popover.behavior = .transient
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(named: "MenuBarIcon")
                ?? NSImage(systemSymbolName: "character.book.closed.fill", accessibilityDescription: nil)
            image?.isTemplate = true
            image?.size = NSSize(width: 18, height: 18)
            button.image = image
            button.imagePosition = .imageOnly
            button.toolTip = "LingoOS · 单击打开快捷操作，右键打开完整工作台"
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.action = #selector(statusItemClicked(_:))
            button.target = self
        }
        statusItem = item
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            closeMenu()
            MainWindowController.shared.show(pane: .home)
            return
        }
        if popover.isShown { closeMenu(); return }
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: MenuBarView()
            .environmentObject(AppState.shared).environmentObject(AppSettings.shared))
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        installPopoverDismissMonitors()
    }

    func closeMenu() {
        removePopoverDismissMonitors()
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    private func installPopoverDismissMonitors() {
        removePopoverDismissMonitors()
        popoverGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async { self?.closeMenu() }
        }
        popoverLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, self.popover.isShown else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.closeMenu()
                    return nil
                }
                return event
            }
            let popoverWindow = self.popover.contentViewController?.view.window
            let statusWindow = self.statusItem?.button?.window
            if event.window !== popoverWindow && event.window !== statusWindow {
                self.closeMenu()
            }
            return event
        }
    }

    private func removePopoverDismissMonitors() {
        if let monitor = popoverGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            popoverGlobalMonitor = nil
        }
        if let monitor = popoverLocalMonitor {
            NSEvent.removeMonitor(monitor)
            popoverLocalMonitor = nil
        }
    }

    nonisolated func popoverDidClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            removePopoverDismissMonitors()
        }
    }

    // MARK: - Minimal main menu so ⌘Q / ⌘W / , behave like a normal app

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 LingoOS", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(withTitle: "使用指引…", action: #selector(showOnboarding), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 LingoOS", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 LingoOS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editMenu = NSMenu(title: "编辑")
        for (title, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            editMenu.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let editItem = NSMenuItem(); editItem.submenu = editMenu; mainMenu.addItem(editItem)

        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "工作台概览", action: #selector(showWorkspace), keyEquivalent: "0")
        windowMenu.addItem(withTitle: "阅读与写作", action: #selector(showEditorPane), keyEquivalent: "1")
        windowMenu.addItem(withTitle: "网页翻译", action: #selector(showWebsitesPane), keyEquivalent: "2")
        windowMenu.addItem(withTitle: "文件翻译", action: #selector(showDocumentsPane), keyEquivalent: "3")
        windowMenu.addItem(withTitle: "屏幕与应用", action: #selector(showScreenPane), keyEquivalent: "4")
        windowMenu.addItem(withTitle: "AI 助手", action: #selector(showAIPane), keyEquivalent: "5")
        windowMenu.addItem(withTitle: "实时字幕", action: #selector(showLivePane), keyEquivalent: "6")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "显示 / 隐藏悬浮胶囊", action: #selector(toggleCapsule), keyEquivalent: "")
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }

    @objc func showWorkspace() { MainWindowController.shared.show(pane: .home) }
    @objc func showEditorPane() { MainWindowController.shared.show(pane: .editor) }
    @objc func showWebsitesPane() { MainWindowController.shared.show(pane: .websites) }
    @objc func showDocumentsPane() { MainWindowController.shared.show(pane: .documents) }
    @objc func showScreenPane() { MainWindowController.shared.show(pane: .screen) }
    @objc func showAIPane() { MainWindowController.shared.show(pane: .ai) }
    @objc func showLivePane() { MainWindowController.shared.show(pane: .live) }

    @objc func showAbout() {
        AppState.shared.settingsTab = .permissions
        MainWindowController.shared.show(pane: .settings)
    }

    @objc func showOnboarding() {
        AppState.shared.showOnboarding = true
        MainWindowController.shared.show(pane: .home)
    }

    @objc func showSettings() {
        MainWindowController.shared.show(pane: .settings)
    }

    @objc func toggleCapsule() {
        CapsuleController.shared.toggleVisibility()
    }

    // MARK: - Hotkeys

    func installHotkeys() {
        let settings = AppSettings.shared
        let center = HotkeyCenter.shared
        center.unregisterAll()

        // Reading hotkey only captures selected text; page capture has its own entry.
        let ok1 = center.register(settings.hotkeyPanel, id: "panel") {
            MainActor.assumeIsolated { SelectionCardController.shared.showForSelection() }
        }
        // ⌥S: region OCR
        let okRegion = center.register(HotkeySpec(keyCode: UInt32(kVK_ANSI_S),
                                                  carbonModifiers: UInt32(optionKey)),
                                       id: "region") {
            MainActor.assumeIsolated { RegionOCRController.shared.start() }
        }
        // ⌥⇧S: region pure OCR extract & copy
        let okRegionExtract = center.register(HotkeySpec(keyCode: UInt32(kVK_ANSI_S),
                                                         carbonModifiers: UInt32(optionKey | shiftKey)),
                                              id: "regionOCRCopy") {
            MainActor.assumeIsolated { RegionOCRController.shared.start(mode: .extractOnly) }
        }
        // ⌥Enter: writing mode in the focused input box
        let okInput = center.register(HotkeySpec(keyCode: UInt32(kVK_Return),
                                                 carbonModifiers: UInt32(optionKey)),
                                      id: "input") {
            MainActor.assumeIsolated { InputComposerController.shared.start() }
        }
        let ok2 = center.register(settings.hotkeyInject, id: "inject") {
            MainActor.assumeIsolated { AppState.shared.run(.inject) }
        }
        let ok3 = center.register(settings.hotkeyOCR, id: "ocr") {
            MainActor.assumeIsolated { AppState.shared.run(.panelOCR) }
        }
        let ok4 = center.register(HotkeySpec(keyCode: UInt32(kVK_ANSI_S),
                                             carbonModifiers: UInt32(cmdKey | optionKey)),
                                  id: "summarize") {
            MainActor.assumeIsolated { AppState.shared.run(.summarize, inCapsule: true) }
        }
        if ![settings.hotkeyPanel, settings.hotkeyInject, settings.hotkeyOCR].contains(.defaultPanel) {
            _ = center.register(.defaultPanel, id: "selection") {
                MainActor.assumeIsolated { SelectionCardController.shared.showForSelection() }
            }
        }
        Log.info("hotkeys installed: panel=\(ok1) inject=\(ok2) ocr=\(ok3) summarize=\(ok4) region=\(okRegion) regionExtract=\(okRegionExtract) input=\(okInput)")
    }

    private func observeSettings() {
        let settings = AppSettings.shared
        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                // `objectWillChange` fires before the value lands, so defer one runloop turn.
                DispatchQueue.main.async { self?.installHotkeys() }
            }
            .store(in: &cancellables)
    }
}
