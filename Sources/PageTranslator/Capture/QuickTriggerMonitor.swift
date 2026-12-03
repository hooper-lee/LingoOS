import AppKit

/// Detects three rapid plain spacebar presses inside external input fields.
struct TripleSpaceDetector: Sendable {
    let maxInterval: TimeInterval
    let cooldown: TimeInterval
    private var count = 0
    private var lastTimestamp: TimeInterval = 0
    private var cooldownUntil: TimeInterval = -.infinity

    init(maxInterval: TimeInterval = 0.60, cooldown: TimeInterval = 1.0) {
        self.maxInterval = maxInterval
        self.cooldown = cooldown
    }

    mutating func reset() {
        count = 0
        lastTimestamp = 0
    }

    mutating func recordKeyDown(keyCode: UInt16,
                                modifiers: NSEvent.ModifierFlags,
                                isRepeat: Bool,
                                timestamp: TimeInterval) -> Bool {
        if timestamp < cooldownUntil {
            return false
        }
        let activeModifiers = modifiers.intersection([.command, .option, .control, .shift])
        if keyCode == 49 && !isRepeat && activeModifiers.isEmpty {
            if count == 0 || (timestamp - lastTimestamp) <= maxInterval {
                count += 1
            } else {
                count = 1
            }
            lastTimestamp = timestamp
            if count >= 3 {
                count = 0
                cooldownUntil = timestamp + cooldown
                return true
            }
            return false
        }
        count = 0
        return false
    }
}

/// Detects two rapid ⌘C presses in external apps to translate copied text immediately.
struct DoubleCmdCDetector: Sendable {
    let maxInterval: TimeInterval
    let cooldown: TimeInterval
    private var lastTimestamp: TimeInterval?
    private var cooldownUntil: TimeInterval = -.infinity

    init(maxInterval: TimeInterval = 0.45, cooldown: TimeInterval = 0.8) {
        self.maxInterval = maxInterval
        self.cooldown = cooldown
    }

    mutating func reset() {
        lastTimestamp = nil
    }

    mutating func recordKeyDown(keyCode: UInt16,
                                modifiers: NSEvent.ModifierFlags,
                                isRepeat: Bool,
                                timestamp: TimeInterval) -> Bool {
        if timestamp < cooldownUntil {
            return false
        }
        let activeModifiers = modifiers.intersection([.command, .option, .control, .shift])
        if keyCode == 8 && activeModifiers == .command {
            if isRepeat { return false }
            if let last = lastTimestamp, (timestamp - last) <= maxInterval {
                lastTimestamp = nil
                cooldownUntil = timestamp + cooldown
                return true
            }
            lastTimestamp = timestamp
            return false
        }
        lastTimestamp = nil
        return false
    }
}

/// Watches global keystrokes for quick triggers without requiring Accessibility write injection on key events.
@MainActor
final class QuickTriggerMonitor {
    static let shared = QuickTriggerMonitor()

    private var globalMonitor: Any?
    private var installedWithAccessibility = false
    private var tripleSpace = TripleSpaceDetector()
    private var doubleCmdC = DoubleCmdCDetector()

    func install() {
        guard globalMonitor == nil else { return }
        installedWithAccessibility = Permissions.accessibilityGranted
        Log.info("QuickTriggerMonitor installed (accessibility=\(installedWithAccessibility))")
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isOwn = OfficeInteractionState.isOwnEvent(event)
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags
            let isRepeat = event.isARepeat
            let timestamp = event.timestamp
            Task { @MainActor [weak self] in
                self?.handleGlobalKeyDown(
                    isOwn: isOwn,
                    keyCode: keyCode,
                    modifiers: modifiers,
                    isRepeat: isRepeat,
                    timestamp: timestamp
                )
            }
        }
    }

    func reinstallIfNeeded() {
        guard !installedWithAccessibility && Permissions.accessibilityGranted else { return }
        stop()
        install()
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        tripleSpace.reset()
        doubleCmdC.reset()
    }

    private func handleGlobalKeyDown(isOwn: Bool,
                                     keyCode: UInt16,
                                     modifiers: NSEvent.ModifierFlags,
                                     isRepeat: Bool,
                                     timestamp: TimeInterval) {
        guard !isOwn,
              let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier else {
            tripleSpace.reset()
            doubleCmdC.reset()
            return
        }

        let settings = AppSettings.shared
        if settings.tripleSpaceTranslateEnabled {
            if tripleSpace.recordKeyDown(keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat, timestamp: timestamp) {
                Log.info("QuickTrigger: triple-space in \(front.localizedName ?? "?") (\(front.bundleIdentifier ?? ""))")
                InputComposerController.shared.translateFocusedInputInPlace()
            }
        } else {
            tripleSpace.reset()
        }

        if settings.doubleCmdCTranslateEnabled {
            if doubleCmdC.recordKeyDown(keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat, timestamp: timestamp) {
                Log.info("QuickTrigger: double-Cmd-C in \(front.localizedName ?? "?") (\(front.bundleIdentifier ?? ""))")
                SelectionCardController.shared.translateFromDoubleCopy()
            }
        } else {
            doubleCmdC.reset()
        }
    }
}
