import AppKit

/// Explicit diagnostic for an unsent public fixture only. No Enter/Send events are generated.
@MainActor
enum SelectionWritebackCheck {
    static let fixture = "LingoOS WRITEBACK FIXTURE — keep before 👋. Replace this selected sentence. Keep after unchanged."
    static let selected = "Replace this selected sentence."
    static func runCLI() {
        _ = NSApplication.shared
        var done = false, message: String?
        Task { @MainActor in
            do {
                let bundleID = CommandLine.arguments.contains("--native-fixture") ? "com.apple.TextEdit" : "com.electron.lark"
                guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
                    throw CaptureError.providerUnavailable("Fixture host is not running")
                }
                guard let session = WriteBackSession(app: app) else {
                    throw CaptureError.providerUnavailable("Cannot capture the focused accessible fixture input; no write attempted")
                }
                guard let value = session.originalValue,
                      value.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200B}\u{FEFF}"))) == fixture else {
                    throw CaptureError.providerUnavailable("Only the exact selected public LingoOS WRITEBACK FIXTURE is allowed; no write was attempted.")
                }
                guard session.selectedText == selected, session.canReplaceSelection else {
                    let range = session.selection.map { "\($0.location):\($0.length)" } ?? "unavailable"
                    throw CaptureError.providerUnavailable("Public fixture selection mismatch (UTF-16 range \(range), selected length \((session.selectedText as NSString?)?.length ?? -1)); no write attempted")
                }
                if CommandLine.arguments.contains("--verify-fixture") {
                    print("PASS: public fixture restored after native undo; surrounding content unchanged")
                } else {
                    let mode: WriteBackSession.Mode = CommandLine.arguments.contains("--replace-input-fixture") ? .replaceInput :
                        (CommandLine.arguments.contains("--insert-fixture") ? .insertAfterSelection : .replaceSelection)
                    let board = NSPasteboard.general
                    let saved = (board.pasteboardItems ?? []).map { item in Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type.rawValue, $0) } }) }
                    try await session.write("这是测试译文。", mode: mode)
                    guard session.hasAttemptedWrite else { throw CaptureError.providerUnavailable("Write was not dispatched") }
                    let restored = (board.pasteboardItems ?? []).map { item in Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type.rawValue, $0) } }) }
                    guard saved == restored else { throw CaptureError.providerUnavailable("Clipboard was not restored") }
                    var repeatedWriteRejected = false
                    do { try await session.write("Must not be written twice", mode: mode) }
                    catch { repeatedWriteRejected = true }
                    guard repeatedWriteRejected else { throw CaptureError.providerUnavailable("Repeated write was not rejected") }
                    print("PASS: real \(app.localizedName ?? bundleID) \(mode), complete input readback, clipboard restored and duplicate write rejected; no message sent")
                }
            } catch { message = error.localizedDescription }
            done = true
        }
        let deadline = Date().addingTimeInterval(15)
        while !done && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        if !done { message = "Writeback check timed out" }
        if let message { print("FAIL: " + message) }
        exit(message == nil ? 0 : 1)
    }

}
