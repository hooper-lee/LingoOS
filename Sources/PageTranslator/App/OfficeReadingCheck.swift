import AppKit

@MainActor enum OfficeReadingCheck {
    static func runCLI() {
        _ = NSApplication.shared
        var done = false, failure: String?
        let reader = OfficeReadingController.shared, settings = AppSettings.shared
        let oldLanguage = settings.targetLanguageCode
        Task { @MainActor in
            defer { reader.stop(); settings.targetLanguageCode = oldLanguage; done = true }
            do {
                guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.kingsoft.wpsoffice.mac").first,
                      OfficeDocumentIdentity.capture(app)?.title == "LingoOS-Office-check.docx" else {
                    throw CaptureError.providerUnavailable("Only the public LingoOS-Office-check.docx fixture may be used")
                }
                app.activate(); try await Task.sleep(nanoseconds: 250_000_000)
                settings.targetLanguageCode = "zh-Hans"
                let start = Date()
                reader.start()
                while reader.phase != .ready && reader.phase != .failed {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    if Date().timeIntervalSince(start) > 65 { throw CaptureError.providerUnavailable("Reading fixture timed out") }
                }
                guard reader.phase == .ready,
                      let block = reader.page.blocks.first(where: { $0.source.contains("Hello world") }), let line = block.lines.first,
                      block.translation != nil else { throw CaptureError.providerUnavailable(reader.status) }
                print("PASS: current visible page prepared without selecting text; \(reader.page.blocks.count) blocks; \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                if CommandLine.arguments.contains("--inspect-fixture") {
                    for block in reader.page.blocks { print("FIXTURE: \(block.rect) \(String(reflecting: block.source)) -> \(String(reflecting: block.translation))") }
                }
                let captures = reader.captureCount, requests = reader.translationRequestCount
                let warm = Date()
                for _ in 0..<2000 { guard reader.page.hit(at: CGPoint(x: line.midX, y: line.midY))?.translation != nil else { throw CaptureError.providerUnavailable("Warm hover lost its result") } }
                print("PASS: 2000 prepared hover lookups in \(Date().timeIntervalSince(warm) * 1000) ms")
                reader.setMode(.original); reader.setMode(.page)
                try await Task.sleep(nanoseconds: 150_000_000)
                if let i = CommandLine.arguments.firstIndex(of: "--render-page"), i + 1 < CommandLine.arguments.count,
                   let view = NSApp.windows.first(where: { $0.title == "LingoOS 当前页译文" })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                }
                reader.setMode(.hover)
                guard reader.captureCount == captures && reader.translationRequestCount == requests else { throw CaptureError.providerUnavailable("Mode switching re-captured or re-requested translation") }
                let languageTicket = reader.page.ticket
                reader.targetLanguageCode = "ja"; reader.changeLanguage()
                guard reader.page.completed == 0, reader.page.ticket != languageTicket, reader.captureCount == captures else {
                    throw CaptureError.providerUnavailable("Language switch failed to invalidate old results or reused OCR incorrectly")
                }
                let languageStart = Date()
                while reader.phase != .ready && reader.phase != .failed {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    if Date().timeIntervalSince(languageStart) > 45 { throw CaptureError.providerUnavailable("Language change timed out") }
                }
                guard reader.phase == .ready, reader.captureCount == captures, reader.page.completed == reader.page.blocks.count, !reader.page.blocks.isEmpty else { throw CaptureError.providerUnavailable("Language change did not reuse prepared source text") }
                print("PASS: changing target language clears old results and reuses existing OCR")
                let previousTicket = reader.page.ticket
                reader.refresh()
                guard reader.page.blocks.isEmpty, !reader.page.apply(["stale"], indices: [0], ticket: previousTicket) else {
                    throw CaptureError.providerUnavailable("Page refresh kept stale hover targets")
                }
                let refreshStart = Date()
                while reader.phase != .ready && reader.phase != .failed {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    if Date().timeIntervalSince(refreshStart) > 45 { throw CaptureError.providerUnavailable("Page refresh timed out") }
                }
                guard reader.phase == .ready, reader.captureCount == captures + 1 else { throw CaptureError.providerUnavailable("Page refresh did not prepare a fresh viewport") }
                print("PASS: refreshing removes old coordinates immediately and prepares the new viewport")
                guard let unified = NSApp.windows.first(where: { $0.title == "LingoOS 文档阅读" && $0.isVisible }) else { throw CaptureError.providerUnavailable("Document panel missing") }
                let originalFrame = unified.frame
                let selection = SelectionSnapshot(text: "The project is going well.", appID: app.processIdentifier, appName: "WPS", canWrite: false, writeSession: nil, bounds: nil)
                SelectionToolbarController.shared.present(selection, near: CGPoint(x: 300, y: 300))
                guard reader.hasSelection, unified.isVisible, unified.frame == originalFrame else { throw CaptureError.providerUnavailable("Selection moved to a different panel") }
                guard !NSApp.windows.contains(where: { ["LingoOS 悬停译文", "LingoOS 当前页译文", "LingoOS 划词工具条", "LingoOS 划词翻译"].contains($0.title) && $0.isVisible }) else { throw CaptureError.providerUnavailable("Old floating UI overlaps the unified panel") }
                let selectionCaptures = reader.captureCount
                SelectionToolbarController.shared.perform(.translate)
                let resultStart = Date()
                while reader.result?.state != .done && reader.result?.state != .failed {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    if Date().timeIntervalSince(resultStart) > 45 { throw CaptureError.providerUnavailable("Inline selection result timed out") }
                }
                guard reader.result?.state == .done, reader.result?.targetLanguageCode == reader.targetLanguageCode,
                      unified.isVisible, abs(unified.frame.maxY - originalFrame.maxY) < 1,
                      reader.captureCount == selectionCaptures else { throw CaptureError.providerUnavailable("Result lost language, header position or reused the page pipeline") }
                guard !NSApp.windows.contains(where: { ["LingoOS 划词工具条", "LingoOS 划词翻译"].contains($0.title) && $0.isVisible }) else { throw CaptureError.providerUnavailable("Standalone result appeared") }
                reader.returnToPage()
                guard !reader.hasSelection, reader.result == nil, unified.isVisible, unified.frame == originalFrame else { throw CaptureError.providerUnavailable("Returning to page did not collapse the same panel") }
                print("PASS: page, selection and translated result share one panel, one language and a fixed header; returning to page restores the compact frame")
                reader.stop()
                SelectionToolbarController.shared.present(selection, near: CGPoint(x: 300, y: 300))
                guard reader.isRunning, reader.hasSelection, reader.result == nil else { throw CaptureError.providerUnavailable("Direct selection did not join the unified panel") }
                print("PASS: direct selection works before page reading, without a separate toolbar or automatic translation")
            } catch { failure = error.localizedDescription }
        }
        let deadline = Date().addingTimeInterval(165)
        while !done && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        if !done { failure = "Reading check timed out"; reader.stop(); settings.targetLanguageCode = oldLanguage }
        if let failure { print("FAIL: " + failure) }
        exit(failure == nil ? 0 : 1)
    }
}
