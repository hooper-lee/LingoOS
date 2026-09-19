import AppKit

/// Read-only, opt-in compatibility check. Logs capabilities/counts, never chat contents.
@MainActor
enum WeChatSelectionCheck {
    static let fixture = "The project is going well."
    static func runCLI() {
        _ = NSApplication.shared
        var done = false, failure: String?
        Task { @MainActor in
            defer { SelectionToolbarController.shared.hide(); SelectionCardController.shared.hide(); done = true }
            do {
                let isFixture = CommandLine.arguments.contains("--native-fixture")
                guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: isFixture ? "com.apple.TextEdit" : "com.tencent.xinWeChat").first else {
                    throw CaptureError.providerUnavailable("Fixture host is not running")
                }
                OfficeInteractionState.shared.install()
                app.activate()
                try await Task.sleep(nanoseconds: 200_000_000)
                print("\(app.localizedName ?? "Host"): AX selection available=\(SelectionSnapshot.capture(from: app) != nil); native Copy enabled=\(NativeTextMenu.item(.copy, in: app) != nil); focused window available=\(ClipboardSelectionCandidate.focusedWindow(app) != nil)")
                if CommandLine.arguments.contains("--probe-only") { return }
                let snapshot: SelectionSnapshot
                if isFixture {
                    guard let input = WriteBackSession(app: app), input.originalValue == fixture, input.selectedText == fixture,
                          let window = ClipboardSelectionCandidate.focusedWindow(app) else {
                        throw CaptureError.providerUnavailable("Only the exact selected public text fixture is allowed")
                    }
                    let candidate = ClipboardSelectionCandidate(app: app, window: window,
                        title: AXText.string(window, kAXTitleAttribute) ?? "", revision: OfficeInteractionState.shared.revision)
                    snapshot = SelectionSnapshot(text: "", appID: app.processIdentifier, appName: "Public fixture",
                        canWrite: false, writeSession: nil, bounds: nil, clipboardCandidate: candidate)
                } else {
                    guard let selection = ClipboardSelectionCandidate.candidate(app: app) else {
                        throw CaptureError.providerUnavailable("Select ordinary text in the frontmost WeChat window first")
                    }
                    snapshot = selection
                }
                guard let candidate = snapshot.clipboardCandidate else { throw CaptureError.providerUnavailable("Missing compatibility reader") }
                let board = NSPasteboard.general
                let saved = (board.pasteboardItems ?? []).map { item in Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type.rawValue, $0) } }) }
                let initialCount = board.changeCount
                SelectionToolbarController.shared.present(snapshot, near: NSEvent.mouseLocation)
                guard SelectionToolbarController.shared.isVisible, board.changeCount == initialCount,
                      !snapshot.canWrite else { throw CaptureError.providerUnavailable("Probe changed clipboard or did not present read-only actions") }
                let captured = try await candidate.capture()
                let restored = (board.pasteboardItems ?? []).map { item in Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type.rawValue, $0) } }) }
                guard !captured.text.isEmpty, !captured.canWrite, saved == restored else {
                    throw CaptureError.providerUnavailable("Selection read or clipboard restoration failed")
                }
                print("PASS: \(isFixture ? "public native fixture" : "WeChat") selection toolbar, deferred native Copy (\(captured.text.count) characters), clipboard types restored, no writeback")
                if isFixture {
                    SelectionToolbarController.shared.perform(.translate)
                    let deadline = Date().addingTimeInterval(40)
                    while QuickActionStatus.shared.busy, Date() < deadline {
                        try await Task.sleep(nanoseconds: 100_000_000)
                    }
                    guard QuickActionStatus.shared.phase == .ready, !QuickActionStatus.shared.result.isEmpty,
                          SelectionCardController.shared.hasStandaloneResult else {
                        throw CaptureError.providerUnavailable("Public fixture translation failed: " + QuickActionStatus.shared.detail)
                    }
                    print("PASS: deferred selection action reaches the configured translation engine and displays the shared result card")
                }
            } catch { failure = error.localizedDescription }
        }
        let deadline = Date().addingTimeInterval(45)
        while !done && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        if !done { failure = "WeChat check timed out" }
        if let failure { print("FAIL: " + failure) }
        exit(failure == nil ? 0 : 1)
    }
}
