import AppKit
import ApplicationServices

/// Opt-in diagnostic restricted to a disposable, exact-name fixture and exact source content.
/// Exercises the production WPS selection/writeback path and the host's real undo stack.
@MainActor
enum OfficeIntegrationCheck {
    static let fixtureText = "Hello world. The project is going well.\nSecond paragraph stays unchanged."
    static func runCLI() {
        _ = NSApplication.shared
        OfficeInteractionState.shared.install()
        var done = false, errorText: String?
        Task { @MainActor in
            do {
                guard Permissions.accessibilityGranted else { throw CaptureError.permissionMissing("辅助功能权限不可用") }
                guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.kingsoft.wpsoffice.mac").first,
                      OfficeDocumentIdentity.capture(app)?.title == "LingoOS-Office-check.docx" else {
                    throw CaptureError.providerUnavailable("Only the LingoOS-Office-check.docx fixture may be edited.")
                }
                app.activate()
                try await Task.sleep(nanoseconds: 250_000_000)
                if CommandLine.arguments.contains("--unified-fixture") {
                    try await checkUnifiedPanel(in: app)
                    done = true; return
                }
                guard let candidate = OfficeEditSession.candidate(app: app)?.officeCandidate else {
                    throw CaptureError.providerUnavailable("WPS document selection is unavailable")
                }
                let snapshot = try await candidate.capture()
                guard snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines) == fixtureText,
                      let session = snapshot.writeSession else { throw CaptureError.providerUnavailable("Fixture selection mismatch; no edit performed.") }
                if CommandLine.arguments.contains("--hover-fixture") {
                    OfficeClipboardBridge.key(124)
                    try await Task.sleep(nanoseconds: 150_000_000)
                    defer { OfficeClipboardBridge.key(0, flags: .maskCommand) }
                    let page = try await OfficePageCapture.capture(candidate.document)
                    guard let block = page.blocks.first(where: { $0.source.contains("Hello world") }), let line = block.lines.first else { throw CaptureError.providerUnavailable("Fixture page OCR text not found") }
                    let prepared = OfficeReadingPage(); prepared.load(page)
                    guard prepared.hit(at: CGPoint(x: line.midX, y: line.midY))?.source.contains("Hello world") == true else { throw CaptureError.providerUnavailable("Page hit did not identify the source") }
                    print("PASS: real WPS hover region capture and line hit")
                }
                var translated = "你好世界。\n项目进展顺利。"
                if CommandLine.arguments.contains("--translate-fixture") {
                    let settings = AppSettings.shared
                    translated = try await TranslateRouter.translate(texts: [snapshot.text], source: TargetLanguage.find("en"),
                        target: TargetLanguage.find("zh-Hans")!, preferred: settings.providerID,
                        fallbackToApple: settings.fallbackToApple, config: settings.providerConfig).texts.first ?? ""
                    guard !translated.isEmpty, translated != snapshot.text else { throw CaptureError.providerUnavailable("Fixture translation did not return a translation") }
                    print("PASS: configured provider translated the public WPS fixture")
                }
                try await session.write(translated, mode: .replaceSelection)
                OfficeClipboardBridge.key(6, flags: .maskCommand)
                try await Task.sleep(nanoseconds: 300_000_000)
                guard let secondCandidate = OfficeEditSession.candidate(app: app)?.officeCandidate else { throw CaptureError.providerUnavailable("Fixture lost after undo") }
                let restored = try await secondCandidate.capture()
                guard restored.text == snapshot.text, let insert = restored.writeSession else { throw CaptureError.providerUnavailable("Native undo did not restore original selection") }
                try await insert.write("这是插入译文。", mode: .insertAfterSelection)
                OfficeClipboardBridge.key(6, flags: .maskCommand)
                try await Task.sleep(nanoseconds: 300_000_000)
                // Insertion undo leaves the caret at selection end. Read only the known fixture with Select All.
                OfficeClipboardBridge.key(0, flags: .maskCommand)
                try await Task.sleep(nanoseconds: 120_000_000)
                guard let finalCandidate = OfficeEditSession.candidate(app: app)?.officeCandidate else { throw CaptureError.providerUnavailable("Fixture lost") }
                let final = try await finalCandidate.capture()
                guard final.text.trimmingCharacters(in: .whitespacesAndNewlines) == fixtureText else { throw CaptureError.providerUnavailable("Insertion undo did not restore fixture") }
                guard let stale = final.writeSession else { throw CaptureError.providerUnavailable("Missing stale-target fixture") }
                OfficeClipboardBridge.key(124)
                try await Task.sleep(nanoseconds: 80_000_000)
                do { try await stale.write("Must not be inserted", mode: .replaceSelection); throw CaptureError.providerUnavailable("Stale selection was written") }
                catch {
                    if let session = stale as? OfficeEditSession, session.consumed { throw error }
                }
                OfficeClipboardBridge.key(0, flags: .maskCommand)
                try await Task.sleep(nanoseconds: 80_000_000)
                // Check both inline and paragraph selection boundaries against untouched text.
                for firstLine in ["Hello world.", "Hello world. The project is going well."] {
                    OfficeClipboardBridge.key(123)
                    for _ in firstLine {
                        OfficeClipboardBridge.key(124, flags: .maskShift)
                        try await Task.sleep(nanoseconds: 4_000_000)
                    }
                    guard let partialCandidate = OfficeEditSession.candidate(app: app)?.officeCandidate else { throw CaptureError.providerUnavailable("Missing partial selection") }
                    let partial = try await partialCandidate.capture()
                    guard partial.text == firstLine + (firstLine.count > 12 ? "\n" : ""), let partialSession = partial.writeSession else { throw CaptureError.providerUnavailable("Partial selection mismatch") }
                    let replacement = "你好，项目进展顺利。"
                    try await partialSession.write(replacement, mode: .replaceSelection)
                    OfficeClipboardBridge.key(0, flags: .maskCommand)
                    try await Task.sleep(nanoseconds: 100_000_000)
                    guard let changedCandidate = OfficeEditSession.candidate(app: app)?.officeCandidate else { throw CaptureError.providerUnavailable("Missing edited fixture") }
                    let changed = try await changedCandidate.capture()
                    guard changed.text.trimmingCharacters(in: .whitespacesAndNewlines) == replacement + (firstLine.count > 12 ? "" : " The project is going well.") + "\nSecond paragraph stays unchanged." else { throw CaptureError.providerUnavailable("Unselected text changed") }
                    OfficeClipboardBridge.key(6, flags: .maskCommand)
                    try await Task.sleep(nanoseconds: 200_000_000)
                    OfficeClipboardBridge.key(0, flags: .maskCommand)
                    try await Task.sleep(nanoseconds: 100_000_000)
                    guard let endingCandidate = OfficeEditSession.candidate(app: app)?.officeCandidate else { throw CaptureError.providerUnavailable("Missing restored fixture") }
                    let ending = try await endingCandidate.capture()
                    guard ending.text.trimmingCharacters(in: .whitespacesAndNewlines) == fixtureText else { throw CaptureError.providerUnavailable("Partial edit undo failed") }
                }
                print("PASS: real WPS selection capture, replacement readback, insertion readback, native undo, stale-selection rejection, unselected paragraph preserved and original text restored")
            } catch { errorText = error.localizedDescription }
            done = true
        }
        let deadline = Date().addingTimeInterval(CommandLine.arguments.contains("--unified-fixture") ? 120 : 55)
        while !done && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        if !done { errorText = "Office integration check timed out" }
        if let errorText { print("FAIL: " + errorText) }
        exit(errorText == nil ? 0 : 1)
    }
    private static func checkUnifiedPanel(in app: NSRunningApplication) async throws {
        let reader = OfficeReadingController.shared, settings = AppSettings.shared
        let originalLanguage = settings.targetLanguageCode
        defer { reader.stop(); settings.targetLanguageCode = originalLanguage }
        settings.targetLanguageCode = "zh-Hans"
        for mode in [WriteBackSession.Mode.replaceSelection, .insertAfterSelection] {
            guard let candidate = OfficeEditSession.candidate(app: app), let pending = candidate.officeCandidate else { throw CaptureError.providerUnavailable("Missing fixture selection") }
            // Verify the exact disposable content before allowing the normal UI path to edit it.
            let verified = try await pending.capture()
            guard verified.text.trimmingCharacters(in: .whitespacesAndNewlines) == fixtureText else { throw CaptureError.providerUnavailable("Fixture mismatch; no edit performed") }
            SelectionToolbarController.shared.present(candidate, near: CGPoint(x: 300, y: 300))
            guard reader.hasSelection, let panel = NSApp.windows.first(where: { $0.title == "LingoOS 文档阅读" && $0.isVisible }) else { throw CaptureError.providerUnavailable("Unified selection panel missing; make sure the Mac is unlocked and the fixture remains in front") }
            let top = panel.frame.maxY
            SelectionToolbarController.shared.perform(.translate)
            let start = Date()
            while reader.result?.state != .done && reader.result?.state != .failed {
                try await Task.sleep(nanoseconds: 100_000_000)
                if Date().timeIntervalSince(start) > 40 { throw CaptureError.providerUnavailable("Unified selection translation timed out") }
            }
            guard let card = reader.result, card.state == .done, card.canWrite, card.source.trimmingCharacters(in: .whitespacesAndNewlines) == fixtureText else { throw CaptureError.providerUnavailable(reader.result?.error ?? "Unified editable result missing") }
            card.editingTranslation = true
            card.translation = mode == .replaceSelection ? "你好世界。\n项目进展顺利。" : "这是确认插入的译文。"
            if mode == .replaceSelection { SelectionCardController.shared.replaceSelection(with: card.translation) }
            else { SelectionCardController.shared.insertTranslation(card.translation) }
            let writeStart = Date()
            while card.writing {
                try await Task.sleep(nanoseconds: 100_000_000)
                if Date().timeIntervalSince(writeStart) > 12 { throw CaptureError.providerUnavailable("Unified writeback timed out") }
            }
            guard card.didWrite, card.error == nil, panel.isVisible, abs(panel.frame.maxY - top) < 1 else { throw CaptureError.providerUnavailable(card.error ?? "Writeback confirmation left the unified panel") }
            guard !NSApp.windows.contains(where: { ["LingoOS 划词工具条", "LingoOS 划词翻译"].contains($0.title) && $0.isVisible }) else { throw CaptureError.providerUnavailable("Standalone editor appeared") }
            reader.stop()
            OfficeClipboardBridge.key(6, flags: .maskCommand)
            try await Task.sleep(nanoseconds: 250_000_000)
            OfficeClipboardBridge.key(0, flags: .maskCommand)
            try await Task.sleep(nanoseconds: 120_000_000)
            guard let restore = OfficeEditSession.candidate(app: app)?.officeCandidate,
                  try await restore.capture().text.trimmingCharacters(in: .whitespacesAndNewlines) == fixtureText else { throw CaptureError.providerUnavailable("Native undo did not restore the fixture") }
        }
        print("PASS: real WPS selection enters unified panel, translation expands inline, edited preview replaces/inserts with readback, confirmation stays inline and native undo restores the fixture")
    }

}
