import AppKit
import SwiftUI
import Combine
import QuartzCore

/// Nonactivating quick actions for the current app, with expandable status and results.
@MainActor
final class CapsuleController: NSObject, NSWindowDelegate, ObservableObject {

    static let shared = CapsuleController()

    private var panel: NSPanel?
    private var cancellables = Set<AnyCancellable>()
    private var petHovered = false
    private var roamTask: Task<Void, Never>?
    private var idleActionTask: Task<Void, Never>?
    private var deskPoseTask: Task<Void, Never>?
    private var isSnappingDockEdge = false
    @Published private(set) var petWalking = false
    @Published private(set) var petTapSequence = 0
    @Published private(set) var petDeskPose = false

    private static let originKey = "pt.capsuleOrigin"
    static let compactSize = NSSize(width: 260, height: 120)
    static let pillSize = NSSize(width: 62, height: 184)
    static let expandedSize = NSSize(width: 368, height: 330)

    static var currentCompactSize: NSSize {
        AppSettings.shared.capsuleStyle == .pill ? pillSize : compactSize
    }

    private static var targetSize: NSSize {
        AppState.shared.capsuleExpanded ? expandedSize : currentCompactSize
    }

    func install() {
        observeVisibility()
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] _ in
                DispatchQueue.main.async { self?.sync() }
            }.store(in: &cancellables)
        }
        observeState()
        observeExpanded()
        observePetRoaming()
        observePetIdleActions()
        sync()
        syncSize()
    }

    /// The capsule is the *idle* form of the app: it exists only while the main window is not
    /// on screen (closed or miniaturized) and the user hasn't disabled it in settings.
    var suspendedForCapture = false

    func sync() {
        let shouldShow = !suspendedForCapture && AppSettings.shared.showCapsule && !(MainWindowController.shared.isWindowOnScreen && NSApp.isActive)
        shouldShow ? show() : hide()
    }

    func toggleVisibility() {
        AppSettings.shared.showCapsule.toggle()
        sync()
    }

    var isVisible: Bool { panel?.isVisible ?? false }
    func contains(_ point: CGPoint) -> Bool { panel?.isVisible == true && panel?.frame.contains(point) == true }

    // MARK: - Show / hide

    func show() {
        let panel = ensurePanel()
        positionIfNeeded(panel)
        panel.orderFrontRegardless()
        // Switching the activation policy (regular <-> accessory) makes AppKit hide the app's
        // windows *asynchronously*, which can clobber the orderFrontRegardless above. Re-assert
        // on the next runloop turn, after the policy change has settled.
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, !self.suspendedForCapture, AppSettings.shared.showCapsule, !(MainWindowController.shared.isWindowOnScreen && NSApp.isActive) else { return }
            panel?.orderFrontRegardless()
        }
    }

    func hide() {
        petWalking = false
        petHovered = false
        stopDeskPose()
        panel?.orderOut(nil)
    }

    private var stateCancellable: AnyCancellable?

    /// Mirror the state machine into the panel's accessibility label so external tests (and
    /// VoiceOver) can read what the capsule is showing.
    private func observeState() {
        stateCancellable = AppState.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateAccessibilityLabel() }
            }
        QuickActionStatus.shared.objectWillChange
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateAccessibilityLabel() } }
            .store(in: &cancellables)
        updateAccessibilityLabel()
    }

    private func updateAccessibilityLabel() {
        let quick = QuickActionStatus.shared
        let text = AppState.shared.busy ? AppState.shared.capsuleStatusText : quick.title + " · " + quick.detail
        panel?.setAccessibilityLabel(text)
        panel?.title = "LingoOS 外星人宠物"
    }

    /// Grow/shrink keeping the top edge anchored, so expanding never jumps away from the
    /// user's cursor area.
    private func observeExpanded() {
        expandedCancellable = AppState.shared.$capsuleExpanded
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.syncSize() } }
    }

    private var expandedCancellable: AnyCancellable?

    func syncSize() {
        guard let panel else { return }
        let target = Self.targetSize
        var frame = panel.frame
        let top = frame.maxY
        let oldMidY = frame.midY
        let oldMinX = frame.minX
        let oldMaxX = frame.maxX
        frame.size = target
        if AppSettings.shared.capsuleStyle == .pill {
            if let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                if AppState.shared.capsuleExpanded {
                    frame.origin.x = AppSettings.shared.capsuleDockEdge == .trailing
                        ? visible.maxX - target.width - 10
                        : visible.minX + 10
                    frame.origin.y = max(visible.minY + 8, min(oldMidY - target.height / 2, visible.maxY - target.height - 8))
                } else {
                    frame.origin.x = AppSettings.shared.capsuleDockEdge == .trailing
                        ? visible.maxX - target.width
                        : visible.minX
                    frame.origin.y = max(visible.minY + 12, min(oldMidY - target.height / 2, visible.maxY - target.height - 12))
                }
            } else {
                frame.origin.y = top - target.height
            }
        } else {
            frame.origin.y = top - target.height
            if let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                let wasCloserToRight = abs(visible.maxX - oldMaxX) < abs(oldMinX - visible.minX)
                frame.origin.x = wasCloserToRight ? oldMaxX - target.width : oldMinX
                frame.origin.x = max(visible.minX + 4, min(frame.origin.x, visible.maxX - target.width - 4))
                if frame.minY < visible.minY { frame.origin.y = visible.minY + 4 }
                if frame.maxY > visible.maxY { frame.origin.y = visible.maxY - target.height - 4 }
            }
        }
        panel.setFrame(frame, display: true)
    }

    func snapPillToScreenEdge(animated: Bool = true) {
        guard AppSettings.shared.capsuleStyle == .pill,
              !AppState.shared.capsuleExpanded,
              let panel,
              let visible = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let newEdge: CapsuleDockEdge = panel.frame.midX < visible.midX ? .leading : .trailing
        if AppSettings.shared.capsuleDockEdge != newEdge {
            isSnappingDockEdge = true
            AppSettings.shared.capsuleDockEdge = newEdge
            isSnappingDockEdge = false
        }
        let targetX = newEdge == .trailing ? visible.maxX - panel.frame.width : visible.minX
        let targetY = max(visible.minY + 12, min(panel.frame.origin.y, visible.maxY - panel.frame.height - 12))
        let targetOrigin = NSPoint(x: targetX, y: targetY)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.20
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrameOrigin(targetOrigin)
            }
        } else {
            panel.setFrameOrigin(targetOrigin)
        }
        UserDefaults.standard.set(NSStringFromPoint(targetOrigin), forKey: Self.originKey)
    }

    func petWasDragged() {
        petWalking = false
        stopDeskPose()
        clampToVisibleScreen()
    }

    func clampToVisibleScreen() {
        guard let panel else { return }
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            var frame = panel.frame
            let inset: CGFloat = 6
            frame.origin.x = max(visible.minX + inset, min(frame.origin.x, visible.maxX - frame.width - inset))
            frame.origin.y = max(visible.minY + inset, min(frame.origin.y, visible.maxY - frame.height - inset))
            if frame.origin != panel.frame.origin {
                panel.setFrameOrigin(frame.origin)
            }
        }
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: Self.originKey)
    }

    func expandFromPet() {
        stopDeskPose()
        AppState.shared.capsuleExpanded = true
        syncSize()
    }

    func petWasClicked() {
        petWalking = false
        petTapSequence &+= 1
        if petTapSequence % 3 == 1 {
            performDeskPose()
        }
    }

    func setPetHovered(_ hovered: Bool) {
        petHovered = hovered
        if hovered { petWalking = false }
    }

    func stopDeskPose() {
        deskPoseTask?.cancel()
        deskPoseTask = nil
        petDeskPose = false
    }

    func performDeskPose(duration: Duration = .seconds(5.8)) {
        guard !AppState.shared.capsuleExpanded, !AppState.shared.busy,
              AppSettings.shared.capsuleStyle == .alien,
              panel?.isVisible == true else { return }
        deskPoseTask?.cancel()
        petWalking = false
        petDeskPose = true
        deskPoseTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            guard !Task.isCancelled else { return }
            self?.petDeskPose = false
            self?.deskPoseTask = nil
        }
    }

    private func observePetIdleActions() {
        guard !CommandLine.arguments.contains("--regression") else { return }
        idleActionTask?.cancel()
        idleActionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(9)) } catch { return }
            while !Task.isCancelled {
                guard let self else { return }
                if !AppState.shared.capsuleExpanded, !AppState.shared.busy,
                   AppSettings.shared.capsuleStyle == .alien,
                   self.panel?.isVisible == true, !self.petHovered, !self.petWalking {
                    self.performDeskPose()
                    do { try await Task.sleep(for: .seconds(Double.random(in: 42...72))) } catch { return }
                } else {
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                }
            }
        }
    }

    private func observePetRoaming() {
        guard !CommandLine.arguments.contains("--regression") else { return }
        roamTask?.cancel()
        roamTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            while !Task.isCancelled {
                await self?.roamOneStep()
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
            }
        }
    }

    private func roamOneStep() async {
        guard AppSettings.shared.capsuleStyle == .alien,
              AppSettings.shared.petRoaming,
              !AppState.shared.capsuleExpanded,
              !petDeskPose,
              let panel, panel.isVisible,
              !panel.frame.contains(NSEvent.mouseLocation),
              let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let inset: CGFloat = 10
        let minX = visible.minX + inset
        let maxX = visible.maxX - panel.frame.width - inset
        let minY = visible.minY + inset
        let maxY = visible.maxY - panel.frame.height - inset
        guard maxX > minX, maxY > minY else { return }

        let horizontal = CGFloat.random(in: 130...300) * (Bool.random() ? 1 : -1)
        let vertical = CGFloat.random(in: -52...52)
        let start = panel.frame.origin
        var destination = start
        destination.x = max(minX, min(maxX, destination.x + horizontal))
        destination.y = max(minY, min(maxY, destination.y + vertical))
        if abs(destination.x - panel.frame.minX) < 24 {
            destination.x = panel.frame.midX < visible.midX
                ? min(maxX, panel.frame.minX + 110)
                : max(minX, panel.frame.minX - 110)
        }
        petWalking = true
        defer { petWalking = false }
        for step in 1...36 {
            guard !Task.isCancelled, panel.isVisible, !AppState.shared.capsuleExpanded else { return }
            let raw = CGFloat(step) / 36
            let eased = raw < 0.5 ? 2 * raw * raw : 1 - pow(-2 * raw + 2, 2) / 2
            panel.setFrameOrigin(NSPoint(x: start.x + (destination.x - start.x) * eased,
                                         y: start.y + (destination.y - start.y) * eased))
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
        }
    }

    func showPetMenu(for event: NSEvent) {
        guard let view = panel?.contentView else { return }
        let menu = NSMenu(title: "LingoOS")
        let translate = NSMenuItem(title: TargetMonitor.shared.translateTitle,
                                   action: #selector(petTranslate), keyEquivalent: "")
        translate.target = self; menu.addItem(translate)
        let summary = NSMenuItem(title: "总结当前内容", action: #selector(petSummarize), keyEquivalent: "")
        summary.target = self; menu.addItem(summary)
        menu.addItem(.separator())
        let isPill = AppSettings.shared.capsuleStyle == .pill
        let switchStyle = NSMenuItem(
            title: isPill ? "切换为外星人宠物" : "切换为极简胶囊",
            action: #selector(toggleCapsuleStyle),
            keyEquivalent: ""
        )
        switchStyle.target = self; menu.addItem(switchStyle)
        if isPill {
            let switchEdge = NSMenuItem(
                title: AppSettings.shared.capsuleDockEdge == .trailing ? "吸附到屏幕左侧" : "吸附到屏幕右侧",
                action: #selector(toggleDockEdge),
                keyEquivalent: ""
            )
            switchEdge.target = self; menu.addItem(switchEdge)
        } else {
            let roam = NSMenuItem(title: "自动漫游", action: #selector(togglePetRoaming), keyEquivalent: "")
            roam.target = self; roam.state = AppSettings.shared.petRoaming ? .on : .off
            menu.addItem(roam)
        }
        let workspace = NSMenuItem(title: "打开工作台", action: #selector(openWorkspace), keyEquivalent: "")
        workspace.target = self; menu.addItem(workspace)
        let hide = NSMenuItem(title: isPill ? "隐藏胶囊" : "隐藏宠物", action: #selector(hidePet), keyEquivalent: "")
        hide.target = self; menu.addItem(hide)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func petTranslate() { LingoActions.contextualTranslation() }
    @objc private func petSummarize() { LingoActions.contextualSummary() }
    @objc private func toggleCapsuleStyle() {
        AppSettings.shared.capsuleStyle = AppSettings.shared.capsuleStyle == .pill ? .alien : .pill
    }
    @objc private func toggleDockEdge() {
        AppSettings.shared.capsuleDockEdge = AppSettings.shared.capsuleDockEdge == .trailing ? .leading : .trailing
    }
    @objc private func togglePetRoaming() { AppSettings.shared.petRoaming.toggle() }
    @objc private func openWorkspace() { MainWindowController.shared.show(pane: .home) }
    @objc private func hidePet() { AppSettings.shared.showCapsule = false }

    private func observeVisibility() {
        AppSettings.shared.$showCapsule
            .removeDuplicates()
            .sink { [weak self] _ in self?.sync() }
            .store(in: &cancellables)
        AppSettings.shared.$capsuleStyle
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] style in
                DispatchQueue.main.async {
                    if style == .pill {
                        self?.petWalking = false
                        self?.stopDeskPose()
                    }
                    self?.syncSize()
                }
            }
            .store(in: &cancellables)
        AppSettings.shared.$capsuleDockEdge
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self, !self.isSnappingDockEdge else { return }
                DispatchQueue.main.async { self.syncSize() }
            }
            .store(in: &cancellables)
    }

    // MARK: - Construction

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }

        let panel = LingoPetPanel(
            contentRect: NSRect(origin: .zero, size: Self.compactSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        let hosting = NSHostingView(rootView: CapsuleView()
            .environmentObject(AppState.shared)
            .environmentObject(AppSettings.shared))
        hosting.frame = NSRect(origin: .zero, size: Self.compactSize)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        self.panel = panel
        updateAccessibilityLabel()
        return panel
    }

    /// First run: bottom-centre of the screen with the cursor. Afterwards the user's drag
    /// position is remembered.
    private func positionIfNeeded(_ panel: NSPanel) {
        let size = Self.targetSize
        if AppSettings.shared.capsuleStyle == .pill, !AppState.shared.capsuleExpanded {
            let savedPoint = UserDefaults.standard.string(forKey: Self.originKey).flatMap { NSPointFromString($0) as NSPoint? }
            let screen = savedPoint.flatMap { pt in NSScreen.screens.first(where: { $0.frame.contains(pt) }) }
                ?? NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
                ?? NSScreen.main
            guard let visible = screen?.visibleFrame else { return }
            let x = AppSettings.shared.capsuleDockEdge == .trailing ? visible.maxX - size.width : visible.minX
            let baseY = savedPoint?.y ?? (visible.midY - size.height / 2)
            let y = max(visible.minY + 12, min(baseY, visible.maxY - size.height - 12))
            panel.setFrameOrigin(NSPoint(x: x, y: y))
            return
        }
        if let saved = UserDefaults.standard.string(forKey: Self.originKey),
           let point = NSPointFromString(saved) as NSPoint?,
           let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            let visible = screen.visibleFrame
            let inset: CGFloat = 6
            panel.setFrameOrigin(NSPoint(
                x: max(visible.minX + inset, min(point.x, visible.maxX - size.width - inset)),
                y: max(visible.minY + inset, min(point.y, visible.maxY - size.height - inset))
            ))
            return
        }
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = NSPoint(x: visible.midX - size.width / 2,
                             y: visible.minY + 28)
        panel.setFrameOrigin(origin)
    }

    // MARK: - NSWindowDelegate

    nonisolated func windowDidMove(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let panel = self.panel else { return }
            UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: Self.originKey)
        }
    }
}

/// Consumes secondary clicks before AppKit can forward them to the desktop or the app below
/// the transparent pet panel. Compact-mode right click always belongs to LingoOS.
@MainActor
private final class LingoPetPanel: NSPanel {
    override func sendEvent(_ event: NSEvent) {
        if !AppState.shared.capsuleExpanded {
            if AppSettings.shared.capsuleStyle == .alien,
               event.type == .leftMouseDown, petBodyContains(event.locationInWindow) {
                trackPetDrag(from: event)
                return
            }
            if event.type == .rightMouseDown {
                CapsuleController.shared.showPetMenu(for: event)
                return
            }
            if event.type == .rightMouseUp { return }
        }
        super.sendEvent(event)
    }

    /// Own the mouse until button-up. Without an event-tracking loop, a borderless transparent
    /// panel loses dragged events as soon as the pointer leaves the small pet body.
    private func trackPetDrag(from down: NSEvent) {
        let startMouse = NSEvent.mouseLocation
        let startOrigin = frame.origin
        var moved = false
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]

        while let event = NSApp.nextEvent(matching: mask, until: .distantFuture,
                                          inMode: .eventTracking, dequeue: true) {
            if event.type == .leftMouseUp { break }
            let mouse = NSEvent.mouseLocation
            let dx = mouse.x - startMouse.x
            let dy = mouse.y - startMouse.y
            if hypot(dx, dy) > 2 { moved = true }
            guard moved else { continue }
            var origin = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
            if let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                origin.x = max(visible.minX, min(origin.x, visible.maxX - frame.width))
                origin.y = max(visible.minY, min(origin.y, visible.maxY - frame.height))
            }
            setFrameOrigin(origin)
        }

        if moved {
            CapsuleController.shared.petWasDragged()
        } else if down.clickCount >= 2 {
            CapsuleController.shared.expandFromPet()
        } else {
            CapsuleController.shared.petWasClicked()
        }
    }

    /// AppKit coordinates have their origin at the lower-left. The pet occupies the left
    /// 96 points; the independent speech bubble begins to its right.
    private func petBodyContains(_ point: NSPoint) -> Bool {
        NSRect(x: 0, y: 0, width: 96, height: 108).contains(point)
    }
}
