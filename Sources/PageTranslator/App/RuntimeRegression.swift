import Foundation
import AppKit
import CoreImage
import SwiftUI
import WebKit
import PDFKit


final class RuntimeTests {
    @MainActor func testClipboardSelectionRequiresFreshText() async throws {
        XCTAssertTrue(ClipboardSelectionCandidate.supports("com.tencent.xinWeChat"))
        XCTAssertFalse(ClipboardSelectionCandidate.supports("com.electron.lark"))
        XCTAssertFalse(ClipboardSelectionCandidate.supports(nil))
        XCTAssertTrue(NativeTextMenu.matches(.copy, identifier: "copy:", key: nil, modifiers: nil))
        XCTAssertTrue(NativeTextMenu.matches(.copy, identifier: "qt_itemFired:", key: "C", modifiers: 0))
        XCTAssertTrue(NativeTextMenu.matches(.selectAll, identifier: "selectAll:", key: nil, modifiers: nil))
        XCTAssertTrue(NativeTextMenu.matches(.selectAll, identifier: nil, key: "a", modifiers: 0))
        XCTAssertFalse(NativeTextMenu.matches(.copy, identifier: nil, key: "c", modifiers: 1))
        XCTAssertFalse(NativeTextMenu.matches(.copy, identifier: "paste:", key: "v", modifiers: 0))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Old clipboard must not become a translation source", forType: .string)
        var owned = board.changeCount, copies = 0
        let source = try await ClipboardSelectionCandidate.readSelection(board: board, owned: &owned, validate: {}) {
            copies += 1
            XCTAssertTrue(board.string(forType: .string) == nil)
            board.clearContents() // Simulate the host taking clipboard ownership.
            board.setString("Public selected sentence", forType: .string)
        }
        XCTAssertEqual(source, "Public selected sentence")
        XCTAssertEqual(copies, 1)
        XCTAssertEqual(owned, board.changeCount)
        do {
            _ = try await ClipboardSelectionCandidate.readSelection(board: board, owned: &owned, validate: {}) {
                board.clearContents()
                board.setData(Data([0, 1, 2]), forType: .png)
            }
            XCTFail("Non-text clipboard accepted as selection")
        } catch {}
        var stale = false
        do {
            _ = try await ClipboardSelectionCandidate.readSelection(board: board, owned: &owned, validate: {
                if stale { throw CaptureError.providerUnavailable("Selection changed") }
            }) {
                board.clearContents()
                board.setString("Late result", forType: .string); stale = true
            }
            XCTFail("Selection changed during copy was accepted")
        } catch {}
        let count = board.changeCount
        do {
            _ = try await ClipboardSelectionCandidate.readSelection(board: board, owned: &owned, validate: {
                throw CaptureError.providerUnavailable("Wrong window")
            }) { XCTFail("Copy dispatched for a stale window") }
            XCTFail("Stale context accepted")
        } catch {}
        XCTAssertEqual(board.changeCount, count)
        do {
            _ = try await ClipboardSelectionCandidate.readSelection(board: board, owned: &owned, validate: {}) {
                board.clearContents()
                board.setString(String(repeating: "字", count: 12_001), forType: .string)
            }
            XCTFail("Oversized selection accepted")
        } catch {}
        let cancelledCopy = Task { @MainActor in
            try await ClipboardSelectionCandidate.readSelection(board: board, owned: &owned, validate: {}) {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(80)) {
                    board.clearContents()
                    board.setString("Delayed native copy", forType: .string)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(20)) { cancelledCopy.cancel() }
        do { _ = try await cancelledCopy.value; XCTFail("Cancelled selection returned text") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(owned, board.changeCount)
        do {
            _ = try await ClipboardSelectionCandidate.readSelection(board: board, owned: &owned, validate: {}, copy: {})
            XCTFail("Timed-out copy returned the previous clipboard")
        } catch {}
        let frame = SelectionToolbarController.frame(near: CGPoint(x: 400, y: 300),
            size: SelectionToolbarController.size(editable: false), visible: CGRect(x: 0, y: 0, width: 1000, height: 700), preferAbove: true)
        XCTAssertTrue(frame.minY > 300)
    }
    @MainActor func testWriteBackRequiresExactNonemptySelection() throws {
        let original = "Before 👋. Replace this. After stays."
        let selected = "Replace this."
        let range = (original as NSString).range(of: selected)
        let captured = CFRange(location: range.location, length: range.length)
        let replacement = try WriteBackPlan(original: original, selectedText: selected, selection: captured,
            text: "已替换。", mode: .replaceSelection)
        XCTAssertEqual(replacement.expectedValue, "Before 👋. 已替换。 After stays.")
        XCTAssertTrue(replacement.matches(range: captured, selectedText: selected, original: original))
        XCTAssertFalse(replacement.matches(range: CFRange(location: range.location, length: 0), selectedText: "", original: original))
        XCTAssertFalse(replacement.matches(range: captured, selectedText: "Other selection", original: original))
        let insertion = try WriteBackPlan(original: original, selectedText: selected, selection: captured,
            text: "插入译文。", mode: .insertAfterSelection)
        XCTAssertEqual(insertion.expectedValue, "Before 👋. Replace this.\n插入译文。 After stays.")
        XCTAssertEqual(insertion.range.length, 0)
        XCTAssertFalse(insertion.matches(range: captured, selectedText: selected, original: original))
        for invalid in [CFRange(location: range.location, length: 0), CFRange(location: -1, length: 3),
                        CFRange(location: 9999, length: 1), CFRange(location: range.location, length: Int.max)] {
            XCTAssertTrue((try? WriteBackPlan(original: original, selectedText: selected, selection: invalid,
                text: "Translation", mode: .replaceSelection)) == nil)
        }
        XCTAssertTrue((try? WriteBackPlan(original: original, selectedText: "mismatch", selection: captured,
            text: "Translation", mode: .replaceSelection)) == nil)
        XCTAssertTrue((try? WriteBackPlan(original: original, selectedText: selected, selection: captured,
            text: "  \n", mode: .insertAfterSelection)) == nil)
        let input = try WriteBackPlan(original: "", selectedText: nil, selection: nil, text: "Hello", mode: .replaceInput)
        XCTAssertEqual(input.expectedValue, "Hello")
        XCTAssertTrue(input.matches(range: CFRange(location: 0, length: 0), selectedText: nil, original: ""))
    }
    @MainActor func testCaptionsFailureOffersSpecificRecovery() {
        // Localized text may vary; the documented domain and code must own recovery.
        let disabled = NSError(domain: "kLSRErrorDomain", code: 201,
            userInfo: [NSLocalizedDescriptionKey: "Localized system message"])
        let wrapped = NSError(domain: "kAFAssistantErrorDomain", code: 203,
            userInfo: [NSUnderlyingErrorKey: disabled])
        let issue = LiveCaptionsIssue.recognition(wrapped)
        XCTAssertEqual(issue.kind, .dictationDisabled)
        XCTAssertEqual(issue.settingsPane, .dictation)
        XCTAssertTrue(issue.details?.contains("kLSRErrorDomain (201)") ?? false)
        XCTAssertEqual(LiveCaptionsIssue.recognition(NSError(domain: "other", code: 201)).kind, .interrupted)
        XCTAssertEqual(LiveCaptionsIssue.recognition(NSError(domain: "kLSRErrorDomain", code: 102)).kind, .languageUnavailable)
        XCTAssertEqual(LiveCaptionsIssue.recognition(NSError(domain: "kAFAssistantErrorDomain", code: 1700)).settingsPane, .speechRecognition)
        XCTAssertEqual(LiveCaptionsIssue.recognition(NSError(domain: "kAFAssistantErrorDomain", code: 1110)).kind, .noSpeech)
        let controller = LiveCaptionsController()
        XCTAssertEqual(controller.actionTitle, "开启实时字幕")
        controller.fail(issue)
        XCTAssertFalse(controller.isRunning)
        XCTAssertFalse(controller.isStarting)
        XCTAssertEqual(controller.statusTitle, "需要开启系统听写")
        XCTAssertEqual(controller.actionTitle, "重试")
        controller.stop()
        XCTAssertEqual(controller.issue, issue)
        // Stop/cancellation must not erase recovery or falsely return to the ready state.
        XCTAssertEqual(controller.statusTitle, issue.title)
    }
    @MainActor func testSummaryUsesNonactivatingSidePanel() {
        ContextResultController.shared.show(title: "Summary fixture", text: "Public summary fixture", atScreenEdge: true)
        guard let panel = NSApp.windows.first(where: { $0.title == "LingoOS · Summary fixture" }) else {
            XCTFail("Summary side panel missing"); return
        }
        defer { panel.orderOut(nil) }
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(MainWindowController.shared.isWindowOnScreen)
        if let visible = panel.screen?.visibleFrame {
            XCTAssertTrue(visible.contains(panel.frame))
            XCTAssertEqual(panel.frame.maxX, visible.maxX - 16)
        }
    }
    func testSelectionGesturesExcludeOrdinaryClicksAndTyping() {
        let start = CGPoint(x: 40, y: 80)
        XCTAssertFalse(SelectionGesture.isMouseSelection(start: nil, end: start, clickCount: 1))
        XCTAssertFalse(SelectionGesture.isMouseSelection(start: start, end: CGPoint(x: 42, y: 81), clickCount: 1))
        XCTAssertTrue(SelectionGesture.isMouseSelection(start: start, end: CGPoint(x: 160, y: 80), clickCount: 1))
        XCTAssertTrue(SelectionGesture.isMouseSelection(start: nil, end: start, clickCount: 2))
        XCTAssertTrue(SelectionGesture.isKeyboardSelection(key: 0, modifiers: .command))
        XCTAssertTrue(SelectionGesture.isKeyboardSelection(key: 124, modifiers: [.shift, .option]))
        XCTAssertFalse(SelectionGesture.isKeyboardSelection(key: 124, modifiers: []))
        XCTAssertFalse(SelectionGesture.isKeyboardSelection(key: 0, modifiers: .shift))
    }
    @MainActor func testSelectionToolbarDoesNotStartProcessing() {
        let controller = SelectionToolbarController.shared
        let status = QuickActionStatus.shared
        let phase = status.phase
        defer { controller.hide() }
        let snapshot = SelectionSnapshot(text: "Public fixture text", appID: getpid(), appName: "Fixture",
                                         canWrite: false, writeSession: nil, bounds: nil)
        controller.present(snapshot, near: CGPoint(x: 300, y: 300))
        XCTAssertTrue(controller.isVisible)
        let panel = NSApp.windows.first { $0.title == "LingoOS 划词工具条" }
        XCTAssertNotNil(panel)
        XCTAssertFalse(panel?.isKeyWindow ?? true)
        XCTAssertTrue(panel?.styleMask.contains(.nonactivatingPanel) ?? false)
        XCTAssertEqual(status.phase, phase)
        XCTAssertFalse(NSApp.windows.contains { $0.title == "LingoOS 划词翻译" && $0.isVisible })
        XCTAssertEqual(SelectionAction.available(editable: false), [.translate, .explain, .summarize, .copy])
        XCTAssertTrue(SelectionAction.available(editable: true).contains(.replace))
        // A stale or forged UI action cannot start a write operation for a read-only snapshot.
        SelectionCardController.shared.perform(snapshot: snapshot, action: .replace)
        XCTAssertEqual(status.phase, phase)
        XCTAssertFalse(NSApp.windows.contains { $0.title == "LingoOS 划词翻译" && $0.isVisible })
        controller.dismissIfUnpinned()
        XCTAssertFalse(controller.isVisible)
    }
    @MainActor func testContextProbeRouting() {
        XCTAssertEqual(TargetMonitor.classify(bundleID: "com.google.Chrome", title: "report.docx"), .web)
        XCTAssertEqual(TargetMonitor.classify(bundleID: "com.microsoft.Word", title: "Report"), .document)
        XCTAssertEqual(TargetMonitor.classify(bundleID: "com.apple.Preview", title: "report.pdf"), .document)
        XCTAssertEqual(TargetMonitor.classify(bundleID: "fixture.editor", title: "Inbox"), .application)
        XCTAssertEqual(TargetMonitor.preferredMode(kind: .web, documentName: "report.docx"), .smart)
        XCTAssertEqual(TargetMonitor.preferredMode(kind: .document, documentName: "report.docx"), .panel)
        XCTAssertEqual(TargetMonitor.preferredMode(kind: .document, documentName: "report.pdf"), .panel)
    }
    @MainActor func testCapsuleFailureDoesNotOpenWorkspace() async throws {
        let state = AppState.shared
        let expanded = state.capsuleExpanded
        defer { state.capsuleExpanded = expanded; CapsuleController.shared.hide() }
        // No rollback exists in this fresh test process; this fails without reading any user content.
        state.run(.officeRollback, inCapsule: true)
        for _ in 0..<100 {
            if !state.busy { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(state.busy)
        XCTAssertEqual(QuickActionStatus.shared.phase, .failed)
        XCTAssertFalse(MainWindowController.shared.isWindowOnScreen)
    }
    @MainActor func testBrowserSwitchClassification() {
        let chrome = BrowserProfile.profile(for: "com.google.Chrome")!
        let jsDisabled = BrowserScriptCapture.classify(
            message: "Google Chrome got an error: Executing JavaScript through AppleScript is turned off.",
            code: 12,
            profile: chrome
        )
        if case .javascriptFromAppleEventsDisabled(let name) = jsDisabled as? CaptureError {
            XCTAssertEqual(name, "Chrome")
        } else {
            XCTFail("Expected javascriptFromAppleEventsDisabled for Chrome JS off")
        }
        let safari = BrowserProfile.profile(for: "com.apple.Safari")!
        let safariDisabled = BrowserScriptCapture.classify(
            message: "You must enable the 'Allow JavaScript from Apple Events' option in Safari's Develop menu.",
            code: 1751,
            profile: safari
        )
        if case .javascriptFromAppleEventsDisabled(let name) = safariDisabled as? CaptureError {
            XCTAssertEqual(name, "Safari")
        } else {
            XCTFail("Expected javascriptFromAppleEventsDisabled for Safari JS off")
        }
        let autoDenied = BrowserScriptCapture.classify(
            message: "Not authorized to send Apple events to Google Chrome.",
            code: -1743,
            profile: chrome
        )
        if case .permissionMissing(let detail) = autoDenied as? CaptureError {
            XCTAssertTrue(detail.contains("自动化权限"))
        } else {
            XCTFail("Expected permissionMissing for -1743 automation denial")
        }
        XCTAssertTrue((CaptureError.javascriptFromAppleEventsDisabled("Chrome").errorDescription ?? "").contains("允许 Apple 事件中的 JavaScript"))
    }
    @MainActor func testWindowReopenPreservesActivePane() {
        let state = AppState.shared
        let origPane = state.mainPane
        let origTab = state.settingsTab
        defer {
            MainWindowController.shared.hide()
            state.mainPane = origPane
            state.settingsTab = origTab
        }
        state.mainPane = .settings
        state.settingsTab = .backend
        MainWindowController.shared.show()
        XCTAssertEqual(state.mainPane, .settings)
        XCTAssertEqual(state.settingsTab, .backend)
        MainWindowController.shared.show(pane: .home)
        XCTAssertEqual(state.mainPane, .home)
    }
    @MainActor func testAIAssistantWindowDoesNotOverflowAfterSending() {
        let state = AppState.shared
        let ai = AIAssistantModel.shared
        let origPane = state.mainPane
        defer {
            ai.clearConversation()
            MainWindowController.shared.hide()
            state.mainPane = origPane
        }
        MainWindowController.shared.show(pane: .ai)
        guard let window = MainWindowController.shared.currentWindow else {
            XCTFail("Missing main window"); return
        }
        let host = window.contentViewController as? NSHostingController<AnyView>
        XCTAssertNotNil(host)
        XCTAssertEqual(host?.sizingOptions, [])
        XCTAssertEqual(window.minSize, NSSize(width: 780, height: 540))
        if let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            let targetWidth = min(900, visible.width)
            let targetHeight = min(600, visible.height)
            window.setFrame(
                NSRect(x: visible.midX - targetWidth / 2,
                       y: visible.midY - targetHeight / 2,
                       width: targetWidth,
                       height: targetHeight),
                display: true
            )
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        let frameBefore = window.frame
        ai.contextExpanded = false
        ai.messages = [
            ExplanationMessage(role: .user, text: "你好"),
            ExplanationMessage(role: .assistant, text: String(repeating: "这是一段较长的回复测试文本，用于验证多行排版不会撑破窗口约束。", count: 12))
        ]
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(abs(window.frame.width - frameBefore.width) <= 1.0)
        XCTAssertTrue(abs(window.frame.height - frameBefore.height) <= 1.0)
        if let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            XCTAssertTrue(window.frame.minX >= visible.minX - 1.0)
            XCTAssertTrue(window.frame.maxX <= visible.maxX + 1.0)
            XCTAssertTrue(window.frame.minY >= visible.minY - 1.0)
            XCTAssertTrue(window.frame.maxY <= visible.maxY + 1.0)
        }
    }
    @MainActor func testAccessibilityDiagnosticMessages() {
        let translocated = Permissions.accessibilityDiagnosticMessage(
            bundlePath: "/private/var/folders/xx/yy/T/AppTranslocation/12345678-1234/d/LingoOS.app"
        )
        XCTAssertTrue(translocated.contains("临时压缩包"))
        XCTAssertTrue(translocated.contains("应用程序"))

        let downloads = Permissions.accessibilityDiagnosticMessage(
            bundlePath: "/Users/tester/Downloads/LingoOS.app"
        )
        XCTAssertTrue(downloads.contains("Downloads"))
        XCTAssertTrue(downloads.contains("一键修复权限"))

        let installed = Permissions.accessibilityDiagnosticMessage(
            bundlePath: "/Applications/LingoOS.app"
        )
        XCTAssertTrue(installed.contains("覆盖更新"))
        XCTAssertTrue(installed.contains("一键修复权限"))
        XCTAssertTrue(installed.contains("重启 App"))
    }
    @MainActor func testScreenshotStudioRendererAndToolbar() async throws {
        // 1. State undo/redo & auto-incrementing step badge numbers
        let studio = ScreenshotStudioState()
        XCTAssertEqual(studio.nextStepNumber, 1)
        studio.commitAnnotation(ScreenshotAnnotation(tool: .stepNumber, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 20, y: 20), stepNumber: studio.nextStepNumber))
        XCTAssertEqual(studio.nextStepNumber, 2)
        studio.commitAnnotation(ScreenshotAnnotation(tool: .arrow, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 50, y: 40)))
        XCTAssertEqual(studio.annotations.count, 2)
        studio.undo()
        XCTAssertEqual(studio.annotations.count, 1)
        XCTAssertTrue(studio.canRedo)
        studio.redo()
        XCTAssertEqual(studio.annotations.count, 2)

        // 2. Render annotated screenshot + privacy mosaic/blur into Retina CGImage + PNG
        let ctx = CGContext(
            data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(NSColor.systemBlue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 120))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 20, y: 20, width: 60, height: 40))
        let baseBackdrop = ctx.makeImage()!
        let backdrop = ScreenBackdrop(frame: CGRect(x: 0, y: 0, width: 100, height: 60), scale: 2.0, image: baseBackdrop)
        let annotations: [ScreenshotAnnotation] = [
            ScreenshotAnnotation(tool: .mosaic, start: CGPoint(x: 5, y: 5), end: CGPoint(x: 35, y: 30), intensity: 10),
            ScreenshotAnnotation(tool: .blur, start: CGPoint(x: 40, y: 10), end: CGPoint(x: 80, y: 45), intensity: 8),
            ScreenshotAnnotation(tool: .rectangle, start: CGPoint(x: 8, y: 8), end: CGPoint(x: 60, y: 48)),
            ScreenshotAnnotation(tool: .ellipse, start: CGPoint(x: 15, y: 15), end: CGPoint(x: 70, y: 50)),
            ScreenshotAnnotation(tool: .line, start: CGPoint(x: 4, y: 4), end: CGPoint(x: 80, y: 52)),
            ScreenshotAnnotation(tool: .arrow, start: CGPoint(x: 10, y: 50), end: CGPoint(x: 85, y: 15)),
            ScreenshotAnnotation(tool: .pen, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 30, y: 35), points: [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 28), CGPoint(x: 30, y: 35)]),
            ScreenshotAnnotation(tool: .highlighter, start: CGPoint(x: 12, y: 20), end: CGPoint(x: 60, y: 20), points: [CGPoint(x: 12, y: 20), CGPoint(x: 60, y: 20)]),
            ScreenshotAnnotation(tool: .stepNumber, start: CGPoint(x: 25, y: 30), end: CGPoint(x: 25, y: 30), stepNumber: 1),
            ScreenshotAnnotation(tool: .text, start: CGPoint(x: 18, y: 18), end: CGPoint(x: 18, y: 18), text: "OK"),
        ]
        let rendered = ScreenshotRenderer.renderFinalImage(
            backdrops: [backdrop],
            overlayOrigin: .zero,
            selectionRect: CGRect(x: 0, y: 0, width: 100, height: 60),
            annotations: annotations,
            scale: 2.0
        )
        XCTAssertNotNil(rendered)
        XCTAssertEqual(rendered?.width ?? 0, 200)
        XCTAssertEqual(rendered?.height ?? 0, 120)
        XCTAssertNotNil(rendered.flatMap { ScreenshotRenderer.pngData(from: $0) })

        // 3. Toolbar placement stays inside screen bounds and flips above near bottom edge
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let barSize = NSSize(width: 680, height: 48)
        let bottomSelection = CGRect(x: 300, y: 10, width: 400, height: 120)
        let flippedFrame = ScreenshotRenderer.toolbarFrame(selectionRect: bottomSelection, toolbarSize: barSize, visible: visible)
        XCTAssertTrue(visible.contains(flippedFrame))
        XCTAssertTrue(flippedFrame.minY >= bottomSelection.maxY)

        // 4. QR code detection on a synthetic QR image
        let qrURL = "https://github.com/hooper-lee/LingoOS"
        let qrFilter = CIFilter(name: "CIQRCodeGenerator")!
        qrFilter.setValue(qrURL.data(using: .utf8), forKey: "inputMessage")
        let scaledQR = qrFilter.outputImage!.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        let padExtent = scaledQR.extent.insetBy(dx: -24, dy: -24)
        let whiteBG = CIImage(color: .white).cropped(to: padExtent)
        let composedQR = scaledQR.composited(over: whiteBG)
        let qrCG = CIContext().createCGImage(composedQR, from: padExtent)!
        let decoded = await ScreenshotQRScanner.scan(qrCG)
        XCTAssertEqual(decoded, [qrURL])

        // 5. Real NSHostingView<ScreenshotToolbarView> lays out non-zero inside ScreenshotCanvasView
        let actions = ScreenshotToolbarActions(
            onDragBy: { _ in },
            onPin: {},
            onTranslate: { _ in },
            onExtractText: {},
            onScanQR: {},
            onAskAI: {},
            onUndo: {},
            onSave: {},
            onCancel: {},
            onConfirm: {},
            onToolChanged: {}
        )
        let host = NSHostingView(rootView: ScreenshotToolbarView(state: studio, actions: actions))
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(host.fittingSize.width >= 480)
        XCTAssertTrue(host.fittingSize.height >= 44)

        let canvas = ScreenshotCanvasView(
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            backdrops: [ScreenBackdrop(frame: CGRect(x: 0, y: 0, width: 1200, height: 800), scale: 2.0, image: baseBackdrop)],
            overlayOrigin: .zero,
            studioState: studio
        )
        canvas.attachToolbar(host)
        canvas.setSelectionRectForTesting(CGRect(x: 200, y: 260, width: 700, height: 300))
        canvas.positionToolbar(in: CGRect(x: 0, y: 0, width: 1200, height: 800), preservingTop: false, userMoved: false)
        XCTAssertFalse(host.isHidden)
        XCTAssertTrue(host.frame.width >= 480)
        XCTAssertTrue(host.frame.height >= 44)
        XCTAssertTrue(host.frame.maxY <= 260)
    }
    @MainActor func testOCRResultFitsWrappedTextAndScreen() {
        let screen = NSRect(x: -1280, y: -200, width: 1280, height: 720)
        let tinyRegion = NSRect(x: -15, y: 505, width: 30, height: 30)
        let short = RegionOCRController.resultFrame(lines: ["Hello"], region: tinyRegion, visible: screen)
        let long = RegionOCRController.resultFrame(lines: [String(repeating: "Long wrapped translation. ", count: 100)],
                                                   region: tinyRegion, visible: screen)
        XCTAssertTrue(screen.contains(short))
        XCTAssertTrue(screen.contains(long))
        XCTAssertTrue(long.height > short.height)
        XCTAssertTrue(short.width >= 360)
        let smallScreen = NSRect(x: 0, y: 0, width: 320, height: 240)
        XCTAssertTrue(smallScreen.contains(RegionOCRController.resultFrame(lines: ["Hello"], region: tinyRegion, visible: smallScreen)))
    }
    @MainActor func testSelectionPlacementStaysOnScreen() {
        for screen in [NSRect(x: 0, y: 30, width: 1440, height: 870),
                       NSRect(x: -1280, y: -200, width: 1280, height: 720),
                       NSRect(x: 0, y: 0, width: 400, height: 300)] {
            for point in [NSPoint(x: screen.minX, y: screen.minY),
                          NSPoint(x: screen.maxX, y: screen.maxY),
                          NSPoint(x: screen.midX, y: screen.midY)] {
                let frame = SelectionCardController.frame(near: point, visible: screen)
                XCTAssertTrue(screen.contains(frame))
                for editable in [false, true] {
                    XCTAssertTrue(screen.contains(SelectionToolbarController.frame(near: point,
                        size: SelectionToolbarController.size(editable: editable), visible: screen)))
                }
            }
        }
    }
    @MainActor func testExplanationPanelAcceptsKeyboardFocus() {
        let panel = LingoFocusablePanel(contentRect: NSRect(x: 100, y: 100, width: 420, height: 220),
            styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.becomesKeyOnlyIfNeeded = false
        let field = NSTextField(frame: NSRect(x: 20, y: 20, width: 320, height: 32))
        panel.contentView = field
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil) }
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.makeFirstResponder(field))
        field.currentEditor()?.insertText("可以输入")
        XCTAssertEqual(field.stringValue, "可以输入")
    }
    @MainActor func testConversationAcceptsClipboardImages() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let image = NSImage(size: NSSize(width: 80, height: 60))
        image.lockFocus()
        NSColor.systemRed.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 80, height: 60)).fill()
        image.unlockFocus()
        board.clearContents()
        XCTAssertTrue(board.writeObjects([image]))
        let attachments = try ExplanationAttachment.images(from: board, limit: 4)
        XCTAssertEqual(attachments.count, 1)
        XCTAssertTrue(!attachments[0].data.isEmpty)
        XCTAssertNotNil(attachments[0].image)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("clipboard-image-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: file) }
        try attachments[0].data.write(to: file)
        board.clearContents()
        XCTAssertTrue(board.writeObjects([file as NSURL]))
        let fileAttachments = try ExplanationAttachment.images(from: board, limit: 4)
        XCTAssertEqual(fileAttachments.count, 1)
        XCTAssertEqual(fileAttachments[0].name, file.lastPathComponent)
    }
    @MainActor func testCapsuleWindowVisibilityAndExpansion() {
        let settings = AppSettings.shared, state = AppState.shared
        let wasEnabled = settings.showCapsule, wasExpanded = state.capsuleExpanded
        let wasStyle = settings.capsuleStyle, wasDockEdge = settings.capsuleDockEdge
        let wasOnboardingDone = settings.hasCompletedOnboarding
        let controller = CapsuleController.shared
        defer {
            settings.showCapsule = wasEnabled; state.capsuleExpanded = wasExpanded
            settings.capsuleStyle = wasStyle; settings.capsuleDockEdge = wasDockEdge
            settings.hasCompletedOnboarding = wasOnboardingDone
            controller.hide()
        }
        settings.hasCompletedOnboarding = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "lingo.hasCompletedOnboarding"))
        if let appDelegate = AppDelegate.shared {
            appDelegate.closeMenu()
            XCTAssertFalse(appDelegate.isMenuShown)
        }
        settings.showCapsule = true; settings.capsuleStyle = .alien; state.capsuleExpanded = false
        controller.install()
        guard let panel = NSApp.windows.first(where: { $0.title == "LingoOS 外星人宠物" }) else {
            XCTFail("Capsule window missing"); return
        }
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertFalse(panel.isMovableByWindowBackground)
        XCTAssertEqual(panel.frame.size, CapsuleController.compactSize)
        XCTAssertTrue(Set(["pdf", "docx", "xlsx", "pptx", "txt"]).isSubset(of: CapsuleController.supportedDropDocumentExtensions))
        XCTAssertTrue(Set(["png", "jpg"]).isSubset(of: CapsuleController.supportedDropImageExtensions))
        settings.capsuleStyle = .pill; settings.capsuleDockEdge = .trailing; controller.syncSize()
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertEqual(panel.frame.size, CapsuleController.pillSize)
        if let contentView = panel.contentView {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            contentView.layoutSubtreeIfNeeded()
            for y in [20, 53, 94, 138] {
                let hit = contentView.hitTest(NSPoint(x: 37, y: CGFloat(y)))
                XCTAssertNotNil(hit)
                XCTAssertTrue(hit !== contentView)
                XCTAssertEqual(hit?.bounds.size, NSSize(width: 50, height: 160))
                if let hit { XCTAssertTrue(hit.visibleRect.contains(hit.bounds)) }
            }
        }
        XCTAssertEqual(CapsuleController.pillZone(localPoint: CGPoint(x: 27, y: 66), dockEdge: .trailing), .translate)
        XCTAssertEqual(CapsuleController.pillZone(localPoint: CGPoint(x: 27, y: 107), dockEdge: .trailing), .expand)
        XCTAssertEqual(CapsuleController.pillZone(localPoint: CGPoint(x: 27, y: 20), dockEdge: .trailing), .body)
        XCTAssertEqual(CapsuleController.pillZone(localPoint: CGPoint(x: 23, y: 66), dockEdge: .leading), .translate)
        XCTAssertEqual(CapsuleController.pillZone(localPoint: CGPoint(x: 23, y: 107), dockEdge: .leading), .expand)
        XCTAssertEqual(CapsuleController.pillZone(localPoint: CGPoint(x: 23, y: 20), dockEdge: .leading), .body)
        if let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            XCTAssertTrue(abs(panel.frame.maxX - visible.maxX) <= 1.0)
            settings.capsuleDockEdge = .leading; controller.syncSize()
            XCTAssertTrue(abs(panel.frame.minX - visible.minX) <= 1.0)
            if let contentView = panel.contentView {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
                contentView.layoutSubtreeIfNeeded()
                for y in [20, 53, 94, 138] {
                    let hit = contentView.hitTest(NSPoint(x: 25, y: CGFloat(y)))
                    XCTAssertNotNil(hit)
                    XCTAssertTrue(hit !== contentView)
                    XCTAssertEqual(hit?.bounds.size, NSSize(width: 50, height: 160))
                    if let hit { XCTAssertTrue(hit.visibleRect.contains(hit.bounds)) }
                }
            }
            if let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: NSPoint(x: 23, y: 131),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1.0
            ), let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: NSPoint(x: 23, y: 131),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 0.0
            ) {
                NSApp.postEvent(up, atStart: true)
                panel.sendEvent(down)
                XCTAssertFalse(state.capsuleExpanded)
            }
            if let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: NSPoint(x: 23, y: 53),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1.0
            ), let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: NSPoint(x: 23, y: 53),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 0.0
            ) {
                NSApp.postEvent(up, atStart: true)
                panel.sendEvent(down)
                XCTAssertTrue(state.capsuleExpanded)
            }
        }
        state.capsuleExpanded = true; controller.syncSize()
        XCTAssertEqual(panel.frame.size, CapsuleController.expandedSize)
        state.capsuleExpanded = false; controller.syncSize()
        XCTAssertEqual(panel.frame.size, CapsuleController.pillSize)
        if let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            XCTAssertTrue(abs(panel.frame.minX - visible.minX) <= 1.0)
            panel.setFrameOrigin(NSPoint(x: visible.midX - 120, y: visible.midY - panel.frame.height / 2))
            controller.snapPillToScreenEdge(animated: true)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.30))
            XCTAssertEqual(settings.capsuleDockEdge, .leading)
            XCTAssertTrue(abs(panel.frame.minX - visible.minX) <= 1.0)

            panel.setFrameOrigin(NSPoint(x: visible.midX + 120, y: visible.midY - panel.frame.height / 2))
            controller.snapPillToScreenEdge(animated: true)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.30))
            XCTAssertEqual(settings.capsuleDockEdge, .trailing)
            XCTAssertTrue(abs(panel.frame.maxX - visible.maxX) <= 1.0)
        }
        controller.suspendedForCapture = true; controller.sync()
        XCTAssertFalse(panel.isVisible)
        controller.suspendedForCapture = false; controller.sync()
        XCTAssertTrue(panel.isVisible)
        state.capsuleExpanded = false; settings.capsuleStyle = .alien; controller.syncSize()
        XCTAssertEqual(panel.frame.size.height, CapsuleController.compactSize.height)
    }
    @MainActor func testQuickActionStatusRejectsStaleResults() {
        let status = QuickActionStatus()
        let old = status.begin("Reading")
        let current = status.begin("Writing")
        status.finish(old, result: "stale")
        XCTAssertTrue(status.busy)
        XCTAssertEqual(status.result, "")
        status.cancel(old)
        XCTAssertTrue(status.busy)
        status.fail(old, message: "stale failure")
        XCTAssertTrue(status.busy)
        var reopened = false
        status.finish(current, result: "latest", reopen: { reopened = true })
        XCTAssertEqual(status.result, "latest")
        XCTAssertTrue(status.canReopen)
        status.showResult()
        XCTAssertTrue(reopened)
        let cancelled = status.begin("OCR")
        status.cancel(cancelled)
        status.finish(cancelled, result: "late completion")
        XCTAssertEqual(status.phase, .cancelled)
        XCTAssertEqual(status.result, "")
        XCTAssertFalse(status.canReopen)
    }
    @MainActor func testWorkspaceActivationTracking() {
        let tracker = LastActiveAppTracker.shared
        tracker.start()
        guard let other = NSWorkspace.shared.runningApplications.first(where: {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }) else { XCTFail("No external application for activation fixture"); return }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: other])
        XCTAssertEqual(tracker.last?.processIdentifier, other.processIdentifier)
    }

    @MainActor func testOfficeHoverHitsAndDocumentAmbiguity() {
        let lines = [("First line", CGRect(x: 100, y: 100, width: 200, height: 18)),
                     ("Second line", CGRect(x: 100, y: 140, width: 200, height: 18))]
        let page = OfficeReadingPage()
        let oldTicket = page.load(OfficePageSnapshot(viewport: CGRect(x: 0, y: 0, width: 600, height: 500),
                                                     blocks: OfficePageCapture.group(lines: lines), layout: .document))
        XCTAssertEqual(page.hit(at: CGPoint(x: 150, y: 146))?.source, "Second line")
        XCTAssertTrue(page.hit(at: CGPoint(x: 400, y: 146)) == nil)
        XCTAssertTrue(page.hit(at: CGPoint(x: 150, y: 129)) == nil)
        XCTAssertTrue(page.apply(["第一行", "第二行"], indices: [0, 1], ticket: oldTicket))
        for _ in 0..<1000 { XCTAssertEqual(page.hit(at: CGPoint(x: 150, y: 146))?.translation, "第二行") }
        page.clearTranslations()
        XCTAssertFalse(page.apply(["旧语言"], indices: [0], ticket: oldTicket))
        XCTAssertTrue(page.hit(at: CGPoint(x: 150, y: 146))?.translation == nil)
        let languageTicket = page.ticket
        page.invalidate()
        XCTAssertFalse(page.apply(["迟到结果"], indices: [0], ticket: languageTicket))
        XCTAssertTrue(page.hit(at: CGPoint(x: 150, y: 146)) == nil)
        let paragraph = OfficePageCapture.group(lines: [("Line one", CGRect(x: 20, y: 20, width: 180, height: 16)),
            ("Line two", CGRect(x: 20, y: 42, width: 180, height: 16)), ("Next paragraph", CGRect(x: 20, y: 110, width: 180, height: 16))])
        XCTAssertEqual(paragraph.count, 2)
        XCTAssertEqual(paragraph[0].lines.count, 2)
        let viewport = CGRect(x: 0, y: 0, width: 500, height: 400)
        let slots = paragraph.map { OfficePageCanvas.slot(for: $0, among: paragraph, viewport: viewport) }
        XCTAssertTrue(slots[0].maxY < slots[1].minY)
        let sheet = OfficePageCapture.group(lines: [
            ("A1", CGRect(x: 20, y: 20, width: 60, height: 15)),
            ("B1", CGRect(x: 130, y: 20, width: 70, height: 15)),
            ("A2", CGRect(x: 20, y: 65, width: 60, height: 15)),
            ("B2", CGRect(x: 130, y: 65, width: 70, height: 15))
        ])
        let gridSlots = sheet.map { OfficePageCanvas.spreadsheetSlot(for: $0, among: sheet, viewport: viewport) }
        XCTAssertTrue(gridSlots[0].maxX <= gridSlots[1].minX)
        XCTAssertTrue(gridSlots[0].maxY <= gridSlots[2].minY)
        let negativeScreen = CGRect(x: -1000, y: -200, width: 1000, height: 700)
        XCTAssertTrue(negativeScreen.contains(OfficeReadingController.clamped(CGRect(x: -20, y: 900, width: 820, height: 80), to: negativeScreen)))
        XCTAssertTrue(DocumentCapture.uniquePath(["/tmp/A/report.docx", "/tmp/B/report.docx"]) == nil)
        XCTAssertEqual(DocumentCapture.uniquePath(["/tmp/A/report.docx", "/tmp/A/./report.docx"]), URL(fileURLWithPath: "/tmp/A/report.docx").standardizedFileURL.resolvingSymlinksInPath().path)
        XCTAssertEqual(OfficeClipboardBridge.normalized("One\r\nTwo\rThree"), "One\nTwo\nThree")
        XCTAssertEqual(OfficeClipboardBridge.replacementText("译文", preservingEdgesOf: "原文\n"), "译文\n")
        XCTAssertEqual(OfficeClipboardBridge.replacementText("译文", preservingEdgesOf: "短语"), "译文")
        XCTAssertEqual(OfficeClipboardBridge.replacementText("译文\n", preservingEdgesOf: "原文\n"), "译文\n")
        XCTAssertEqual(OfficeDocumentIdentity.fileExtension(in: "Report.docx.xlsx"), "xlsx")
        XCTAssertEqual(OfficeDocumentIdentity.fileExtension(in: "Report.DOCX - WPS Office"), "docx")
        XCTAssertEqual(OfficeDocumentIdentity.fileExtension(in: "Report.xlsx.pptx"), "pptx")
        XCTAssertEqual(OfficeDocumentIdentity.fileExtension(in: "Report.docx.txt"), "")
    }
    func testChunkingAndLanguages() {
        XCTAssertTrue(SelfTest.chunkerCheck().ok)
        XCTAssertTrue(SelfTest.languageDetectionCheck().ok)
        XCTAssertTrue(SelfTest.numberedParserCheck().ok)
    }
    func testIncompleteTranslationsCannotReportSuccess() throws {
        XCTAssertEqual(try OpenAICompatibleProvider.parseNumbered("你好\n世界", expected: 2), ["你好", "世界"])
        for reply in ["1. 你好", "1. 你好\ncontinuation", "1. 你好\n3. 世界"] {
            do { _ = try OpenAICompatibleProvider.parseNumbered(reply, expected: 2); XCTFail("Incomplete translation accepted") }
            catch { /* Missing lines must not be silently replaced by the source. */ }
        }
    }
    func testCacheDeduplicatesAndSeparatesContext() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = TranslationCache(directory: dir)
        let first = try await cache.translate(texts: ["Save", "Save", "Cancel"], source: "en", target: "zh", context: "A") { texts in
            XCTAssertEqual(texts, ["Save", "Cancel"]); return ["保存", "取消"]
        }
        XCTAssertEqual(first, ["保存", "保存", "取消"])
        let reopened = TranslationCache(directory: dir)
        let second = try await reopened.translate(texts: ["Save"], source: "en", target: "zh", context: "A") { _ in
            XCTFail("Persistent cache missed"); return [""]
        }
        XCTAssertEqual(second, ["保存"])
        let third = try await reopened.translate(texts: ["Save"], source: "en", target: "zh", context: "B") { _ in ["储存"] }
        XCTAssertEqual(third, ["储存"])
        await reopened.clear()
        let count = await reopened.entryCount
        XCTAssertEqual(count, 0)
    }
    func testLLMReturnsExactlyOnce() async throws {
        TranslationFixtureProtocol.calls = 0
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let provider = OpenAICompatibleProvider(session: session)
        let config = ProviderConfig(deepLKey: "", deepLUsesFreeTier: true, openAIBaseURL: "https://fixture.invalid/v1",
                                    openAIKey: "fixture-only", openAIModel: "fixture", glossary: "", llmStyle: .faithful)
        let output = try await provider.translate(["Hello", "World"], source: TargetLanguage.find("en"), target: TargetLanguage.find("zh-Hans")!, config: config)
        XCTAssertEqual(output, ["你好", "世界"])
        XCTAssertEqual(TranslationFixtureProtocol.calls, 1)
    }
    func testLLMRecoversDroppedBatchItems() async throws {
        RecoveringTranslationFixtureProtocol.calls = 0
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecoveringTranslationFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let provider = OpenAICompatibleProvider(session: session)
        let config = ProviderConfig(deepLKey: "", deepLUsesFreeTier: true, openAIBaseURL: "https://recovery.invalid/v1",
                                    openAIKey: "fixture-only", openAIModel: "fixture", glossary: "", llmStyle: .faithful)
        let output = try await provider.translate(["Alpha", "Beta"], source: TargetLanguage.find("en"), target: TargetLanguage.find("zh-Hans")!, config: config)
        XCTAssertEqual(output, ["甲", "乙"])
        XCTAssertEqual(RecoveringTranslationFixtureProtocol.calls, 3)
    }
    func testExplanationConversationCarriesImageAndHistory() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let provider = OpenAICompatibleProvider(session: session)
        let config = ProviderConfig(deepLKey: "", deepLUsesFreeTier: true, openAIBaseURL: "https://fixture.invalid/v1",
                                    openAIKey: "fixture-only", openAIModel: "vision-fixture", glossary: "", llmStyle: .faithful)
        let image = ExplanationAttachment(name: "fixture.jpg", data: Data([0xFF, 0xD8, 0xFF, 0xD9]))
        _ = try await provider.continueExplanation(source: "Original", translation: "译文", initialAnswer: "首次解释",
            history: [ExplanationMessage(role: .user, text: "上一问"), ExplanationMessage(role: .assistant, text: "上一答")],
            question: "结合图片说明", attachments: [image], config: config)
        guard let content = OpenAICompatibleProvider.visionContent(text: "结合图片说明", attachments: [image]) as? [[String: Any]],
              let imageURL = content.last?["image_url"] as? [String: Any],
              let url = imageURL["url"] as? String else {
            XCTFail("Vision request did not contain the image payload"); return
        }
        XCTAssertTrue(url.hasPrefix("data:image/jpeg;base64,"))
        XCTAssertEqual(content.first?["text"] as? String, "结合图片说明")
    }
    func testWorkspaceAssistantCarriesContextHistoryAndImage() async throws {
        TranslationFixtureProtocol.lastRequestBody = nil
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let provider = OpenAICompatibleProvider(session: session)
        let config = ProviderConfig(deepLKey: "", deepLUsesFreeTier: true, openAIBaseURL: "https://fixture.invalid/v1",
                                    openAIKey: "fixture-only", openAIModel: "vision-fixture", glossary: "", llmStyle: .faithful)
        let image = ExplanationAttachment(name: "context.jpg", data: Data([0xFF, 0xD8, 0xFF, 0xD9]))
        _ = try await provider.continueAIAssistant(subject: "采购方案",
            history: [ExplanationMessage(role: .user, text: "先总结"), ExplanationMessage(role: .assistant, text: "已有总结")],
            prompt: "结合图片继续", attachments: [image], config: config)
        guard let data = TranslationFixtureProtocol.lastRequestBody,
              let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let messages = body["messages"] as? [[String: Any]],
              let system = messages.first?["content"] as? String,
              let content = messages.last?["content"] as? [[String: Any]] else {
            XCTFail("Assistant request was not captured"); return
        }
        XCTAssertTrue(system.contains("采购方案"))
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(content.first?["text"] as? String, "结合图片继续")
        XCTAssertTrue((content.last?["image_url"] as? [String: Any])?["url"] as? String != nil)
    }
    func testCapabilityProbeUsesRealFeatureRequests() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CapabilityFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let report = try await OpenAICompatibleProvider.probeCapabilities(
            baseURL: "https://capability.invalid/v1/", key: "fixture", model: "vision-model", session: session)
        XCTAssertEqual(report.text, .supported)
        XCTAssertEqual(report.vision, .supported)
        XCTAssertEqual(report.structuredOutput, .supported)
        XCTAssertEqual(report.thinkingDisabled, .supported)
        XCTAssertTrue(report.matches(baseURL: "https://capability.invalid/v1", model: "vision-model"))
        XCTAssertFalse(report.matches(baseURL: "https://capability.invalid/v1", model: "other-model"))
    }
    @MainActor func testOfficeCopiesPreserveOriginalAndFormulas() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lingo-regression-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func process(_ path: String, _ args: [String], at directory: URL? = nil) throws -> String {
            let task = Process(); task.executableURL = URL(fileURLWithPath: path); task.arguments = args
            task.currentDirectoryURL = directory
            let pipe = Pipe(); task.standardOutput = pipe
            try task.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile(); task.waitUntilExit()
            if task.terminationStatus != 0 { throw CaptureError.providerUnavailable("Fixture archive failed") }
            return String(data: output, encoding: .utf8) ?? ""
        }
        for (ext, member, xml) in [
            ("docx", "word/document.xml", "<w:document xmlns:w=\"urn:test\"><w:body><w:p><w:pPr/><w:r><w:rPr><w:b/></w:rPr><w:t>Hello world</w:t></w:r></w:p></w:body></w:document>"),
            ("pptx", "ppt/slides/slide1.xml", "<p:sld xmlns:p=\"urn:p\" xmlns:a=\"urn:a\"><a:p><a:r><a:t>Hello world</a:t></a:r></a:p></p:sld>"),
            ("xlsx", "xl/worksheets/sheet1.xml", "<worksheet><sheetData><row><c r=\"A1\" t=\"inlineStr\"><is><t>Hello world</t></is></c><c r=\"B1\"><f>SUM(C1:C2)</f><v>3</v></c></row></sheetData></worksheet>")
        ] {
            let dir = root.appendingPathComponent(ext)
            let part = dir.appendingPathComponent(member)
            try FileManager.default.createDirectory(at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
            try xml.write(to: part, atomically: true, encoding: .utf8)
            let original = root.appendingPathComponent("fixture." + ext)
            _ = try process("/usr/bin/zip", ["-qr", original.path, "."], at: dir)
            let originalData = try Data(contentsOf: original)
            let written = try await OfficeRewriter.translatedCopy(path: original.path, ext: ext, languageSuffix: "zh", openResult: false) { input in
                XCTAssertEqual(input, ["Hello world"]); return ["你好世界"]
            }
            let firstOutput = try Data(contentsOf: written.url)
            let secondOutput = try await OfficeRewriter.translatedCopy(path: original.path, ext: ext, languageSuffix: "zh", openResult: false) { _ in ["再次翻译"] }
            XCTAssertTrue(secondOutput.url != written.url)
            XCTAssertEqual(try Data(contentsOf: written.url), firstOutput)
            XCTAssertEqual(try Data(contentsOf: original), originalData)
            let translatedXML = try process("/usr/bin/unzip", ["-p", written.url.path, member])
            if !translatedXML.contains("你好世界") { XCTFail("Missing translation in " + ext) }
            if ext == "docx" { XCTAssertTrue(translatedXML.contains("<w:b/>")) }
            if ext == "xlsx" { XCTAssertTrue(translatedXML.contains("<f>SUM(C1:C2)</f><v>3</v>")) }
        }
    }

    @MainActor func testPDFWholeFileExportAndSummaryConversation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pt-pdf-regression-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("fixture.pdf")
        let view = RegressionPDFSourceView(frame: CGRect(x: 0, y: 0, width: 595, height: 842))
        try view.dataWithPDF(inside: view.bounds).write(to: source)
        let exported = try await PDFTranslationExporter.export(path: source.path, languageSuffix: "zh-Hans",
            translate: { $0.map { "译文：" + $0 } }, openResult: false)
        if let keep = ProcessInfo.processInfo.environment["LINGO_PDF_FIXTURE_DIR"], !keep.isEmpty {
            let keepURL = URL(fileURLWithPath: keep, isDirectory: true)
            try FileManager.default.createDirectory(at: keepURL, withIntermediateDirectories: true)
            for name in ["source.pdf", "translated.pdf"] {
                try? FileManager.default.removeItem(at: keepURL.appendingPathComponent(name))
            }
            try FileManager.default.copyItem(at: source, to: keepURL.appendingPathComponent("source.pdf"))
            try FileManager.default.copyItem(at: exported, to: keepURL.appendingPathComponent("translated.pdf"))
        }
        guard let document = PDFDocument(url: exported) else { XCTFail("Exported PDF cannot reopen"); return }
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertTrue(document.page(at: 0)?.string?.contains("Source page") == true)
        XCTAssertTrue(document.page(at: 1)?.string?.contains("Source page") == true)
        let image = document.page(at: 1)?.thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox)
        XCTAssertTrue((image?.size.width ?? 0) > 100 && (image?.size.height ?? 0) > 100)

        let summary = SelectionCardModel(source: "source", operation: .summarize)
        summary.translation = "summary answer"; summary.state = .done
        XCTAssertTrue(summary.conversationReady)
        XCTAssertEqual(summary.conversationBaseAnswer, "summary answer")
    }
    func testPrivateModeBlocksAI() async {
        let config = ProviderConfig(deepLKey: "", deepLUsesFreeTier: true, openAIBaseURL: "https://invalid.example",
                                    openAIKey: "unused", openAIModel: "unused", glossary: "", llmStyle: .faithful, localOnly: true)
        do { _ = try await OpenAICompatibleProvider().aiAction("解释", text: "Secret", question: nil, config: config); XCTFail("Expected rejection") }
        catch { XCTAssertTrue(error.localizedDescription.contains("仅本地模式")) }
    }
    @MainActor func testLLMOnlyNoAppleFallback() async {
        let unconfiguredLLM = ProviderConfig(
            deepLKey: "", deepLUsesFreeTier: true,
            openAIBaseURL: "https://api.openai.com/v1", openAIKey: "", openAIModel: "gpt-4o-mini",
            glossary: "", llmStyle: .faithful, localOnly: false
        )
        do {
            _ = try await TranslateRouter.translate(
                texts: ["Hello world"],
                source: nil,
                target: TargetLanguage(code: "zh-Hans", name: "简体中文", localName: "Chinese (Simplified)"),
                preferred: .apple,
                fallbackToApple: true,
                config: unconfiguredLLM
            )
            XCTFail("Expected LLM-only TranslateRouter to fail instead of falling back to Apple")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("LLM"))
        }
        XCTAssertEqual(TranslateRouter.compareTargets(selected: [.apple, .deepL, .openAI], config: unconfiguredLLM), [.openAI])
    }
    @MainActor func testClipboardHistoryStoreAndHotkeys() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lingo-clip-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ClipboardHistoryStore(baseDirectory: tempDir)
        let first = store.recordText("TBA178484-261120-0001", sourceBundleID: "com.electron.lark", sourceAppName: "Lark")
        let link = store.recordText("https://github.com/hooper-lee/LingoOS", sourceBundleID: "com.google.Chrome", sourceAppName: "Chrome")
        XCTAssertNotNil(first)
        XCTAssertEqual(link?.kind, .link)
        XCTAssertEqual(store.items.first?.id, link?.id)

        // Duplicate moves item back to top without duplicating count
        _ = store.recordText("TBA178484-261120-0001")
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.first?.id, first?.id)

        // Synthetic image recording + PNG saved on disk + persistence reload
        let imgCtx = CGContext(
            data: nil, width: 40, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        imgCtx.setFillColor(NSColor.systemBlue.cgColor)
        imgCtx.fill(CGRect(x: 0, y: 0, width: 40, height: 24))
        let png = ScreenshotRenderer.pngData(from: imgCtx.makeImage()!)!
        let imgItem = store.recordImage(png, sourceBundleID: "com.tencent.xinWeChat", sourceAppName: "WeChat")
        XCTAssertEqual(imgItem?.kind, .image)
        XCTAssertNotNil(imgItem.flatMap { store.image(for: $0) })

        // Categories + search + pin surviving clearUnpinned
        let customCat = store.addCategory(name: "工作链接")
        XCTAssertNotNil(customCat)
        if let link, let customCat {
            store.moveItem(link.id, toCategory: customCat.id)
            store.togglePin(id: link.id)
            XCTAssertEqual(store.filteredItems(categoryID: customCat.id, typeFilter: .link, query: "LingoOS").count, 1)
        }
        store.clearUnpinned()
        XCTAssertEqual(store.items.count, 1)

        let reloaded = ClipboardHistoryStore(baseDirectory: tempDir)
        XCTAssertEqual(reloaded.items.count, 1)
        XCTAssertEqual(reloaded.categories.count, 3)

        // All 8 customizable HotkeySpec encode/decode round-trip
        let specs: [HotkeySpec] = [
            .defaultPanel, .defaultRegion, .defaultRegionExtract, .defaultInput,
            .defaultInject, .defaultOCR, .defaultSummarize, .defaultClipboard,
        ]
        for spec in specs {
            XCTAssertEqual(HotkeySpec.decode(spec.encode()), spec)
            XCTAssertFalse(spec.displayString.isEmpty)
        }

        // Custom selection icons have readable labels & resettable TCC services are complete
        for symbol in CustomSelectionAction.iconChoices {
            XCTAssertFalse(CustomSelectionAction.iconDisplayName(for: symbol).isEmpty)
        }
        XCTAssertTrue(Permissions.resettableTCCServices.contains("Accessibility"))
        XCTAssertTrue(Permissions.resettableTCCServices.contains("ScreenCapture"))
        XCTAssertTrue(Permissions.resettableTCCServices.contains("AppleEvents"))
    }
    @MainActor func testStreamingAssistantProducesIncrementalDeltas() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StreamingFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let provider = OpenAICompatibleProvider(session: session)
        let config = ProviderConfig(deepLKey: "", deepLUsesFreeTier: true, openAIBaseURL: "https://stream.invalid/v1",
                                    openAIKey: "fixture", openAIModel: "stream-model", glossary: "", llmStyle: .faithful, localOnly: false)
        var deltas: [String] = []
        let final = try await provider.continueAIAssistant(
            subject: "",
            history: [],
            prompt: "你好",
            attachments: [],
            config: config
        ) { delta in
            deltas.append(delta)
        }
        XCTAssertEqual(deltas, ["流式", "输出", "正常"])
        XCTAssertEqual(final, "流式输出正常")
    }
    @MainActor func testTranslationHistoryDeduplicatesAndCaps() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lingo-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("history.json")
        let store = TranslationHistoryStore(fileURL: file, limit: 3)
        store.record(source: "Hello", translation: "你好", targetLanguageName: "简体中文", origin: "划词")
        store.record(source: "Hello", translation: "你好", targetLanguageName: "简体中文", origin: "划词")
        XCTAssertEqual(store.entries.count, 1)
        store.record(source: "A", translation: "甲", targetLanguageName: "简体中文", origin: "工作台")
        store.record(source: "B", translation: "乙", targetLanguageName: "简体中文", origin: "工作台")
        store.record(source: "C", translation: "丙", targetLanguageName: "简体中文", origin: "输入")
        XCTAssertEqual(store.entries.count, 3)
        XCTAssertEqual(store.entries.first?.source, "C")
        let reloaded = TranslationHistoryStore(fileURL: file, limit: 3)
        XCTAssertEqual(reloaded.entries.map(\.source), ["C", "B", "A"])
        reloaded.clear()
        XCTAssertTrue(reloaded.entries.isEmpty)
    }
    @MainActor func testQuickTriggerDetectors() {
        var space = TripleSpaceDetector(maxInterval: 0.45, cooldown: 1.0)
        XCTAssertFalse(space.recordKeyDown(keyCode: 49, modifiers: [], isRepeat: false, timestamp: 1.0))
        XCTAssertFalse(space.recordKeyDown(keyCode: 49, modifiers: [], isRepeat: false, timestamp: 1.2))
        XCTAssertTrue(space.recordKeyDown(keyCode: 49, modifiers: [], isRepeat: false, timestamp: 1.35))
        // Immediate 4th space during cooldown must not retrigger.
        XCTAssertFalse(space.recordKeyDown(keyCode: 49, modifiers: [], isRepeat: false, timestamp: 1.5))
        // Intervening key resets sequence.
        XCTAssertFalse(space.recordKeyDown(keyCode: 49, modifiers: [], isRepeat: false, timestamp: 3.0))
        XCTAssertFalse(space.recordKeyDown(keyCode: 49, modifiers: [], isRepeat: false, timestamp: 3.1))
        XCTAssertFalse(space.recordKeyDown(keyCode: 0, modifiers: [], isRepeat: false, timestamp: 3.2))
        XCTAssertFalse(space.recordKeyDown(keyCode: 49, modifiers: [], isRepeat: false, timestamp: 3.3))

        XCTAssertEqual(InputComposerController.stripTrailingSpaces("你好世界   "), "你好世界")
        XCTAssertEqual(InputComposerController.stripTrailingSpaces("Hello\u{00A0}  "), "Hello")
        XCTAssertTrue(InputComposerController.hasTrailingSpace("明天。 "))
        XCTAssertFalse(InputComposerController.hasTrailingSpace("Hello"))

        var cmdC = DoubleCmdCDetector(maxInterval: 0.45, cooldown: 0.8)
        XCTAssertFalse(cmdC.recordKeyDown(keyCode: 8, modifiers: [.command], isRepeat: false, timestamp: 10.0))
        XCTAssertFalse(cmdC.recordKeyDown(keyCode: 8, modifiers: [.command], isRepeat: true, timestamp: 10.1))
        XCTAssertTrue(cmdC.recordKeyDown(keyCode: 8, modifiers: [.command], isRepeat: false, timestamp: 10.2))
        // Cooldown prevents 3rd press immediately after.
        XCTAssertFalse(cmdC.recordKeyDown(keyCode: 8, modifiers: [.command], isRepeat: false, timestamp: 10.3))
        // Other shortcut resets pending first press.
        XCTAssertFalse(cmdC.recordKeyDown(keyCode: 8, modifiers: [.command], isRepeat: false, timestamp: 12.0))
        XCTAssertFalse(cmdC.recordKeyDown(keyCode: 9, modifiers: [.command], isRepeat: false, timestamp: 12.1))
        XCTAssertFalse(cmdC.recordKeyDown(keyCode: 8, modifiers: [.command], isRepeat: false, timestamp: 12.2))
    }
    func testDictionaryCandidateAndJSONParsing() throws {
        XCTAssertTrue(DictionaryLookup.isLookupCandidate("ephemeral"))
        XCTAssertTrue(DictionaryLookup.isLookupCandidate("take off"))
        XCTAssertTrue(DictionaryLookup.isLookupCandidate("冗余"))
        XCTAssertFalse(DictionaryLookup.isLookupCandidate("Hello world today is great."))
        XCTAssertFalse(DictionaryLookup.isLookupCandidate("https://example.com"))
        XCTAssertFalse(DictionaryLookup.isLookupCandidate("user@example.com"))
        XCTAssertFalse(DictionaryLookup.isLookupCandidate("line1\nline2"))

        let json = """
        ```json
        {
          "word": "ephemeral",
          "phoneticUS": "/ɪˈfem.ər.əl/",
          "phoneticUK": "/ɪˈfem.ər.əl/",
          "definitions": [{"partOfSpeech": "adj.", "meanings": ["短暂的", "转瞬即逝的"]}],
          "phrases": [{"phrase": "ephemeral art", "meaning": "瞬时艺术"}],
          "examples": [{"source": "Success is ephemeral.", "translation": "成功是短暂的。"}],
          "synonyms": ["transient", "fleeting"]
        }
        ```
        """
        let entry = try DictionaryLookup.parseJSON(json, fallbackWord: "ephemeral")
        XCTAssertEqual(entry.word, "ephemeral")
        XCTAssertEqual(entry.phoneticUS, "/ɪˈfem.ər.əl/")
        XCTAssertEqual(entry.definitions.first?.partOfSpeech, "adj.")
        XCTAssertEqual(entry.definitions.first?.meanings, ["短暂的", "转瞬即逝的"])
        XCTAssertEqual(entry.phrases.first?.phrase, "ephemeral art")
        XCTAssertEqual(entry.examples.count, 1)
        XCTAssertEqual(entry.synonyms, ["transient", "fleeting"])
    }
    func testOCRSmartLineUnwrap() {
        let lines: [OCRCapture.OCRLine] = [
            .init(frame: CGRect(x: 0.05, y: 0.10, width: 0.40, height: 0.03), text: "Rapid implemen-", confidence: 0.9),
            .init(frame: CGRect(x: 0.05, y: 0.135, width: 0.38, height: 0.03), text: "tation of models.", confidence: 0.9),
            .init(frame: CGRect(x: 0.05, y: 0.22, width: 0.35, height: 0.03), text: "• Bullet item one", confidence: 0.9),
            .init(frame: CGRect(x: 0.55, y: 0.10, width: 0.38, height: 0.03), text: "Right column start", confidence: 0.9),
            .init(frame: CGRect(x: 0.55, y: 0.135, width: 0.36, height: 0.03), text: "continues here.", confidence: 0.9),
        ]
        let unwrapped = OCRCapture.mergeLines(lines, smartUnwrap: true, minimumLength: 1)
        XCTAssertEqual(unwrapped.count, 3)
        XCTAssertEqual(unwrapped[0], "Rapid implementation of models.")
        XCTAssertEqual(unwrapped[1], "• Bullet item one")
        XCTAssertEqual(unwrapped[2], "Right column start continues here.")

        let raw = OCRCapture.mergeLines(lines, smartUnwrap: false, minimumLength: 1)
        XCTAssertEqual(raw.count, 5)
    }
    @MainActor func testCustomSelectionActionsRoundTrip() throws {
        let actions = CustomSelectionAction.defaultActions
        let encoded = try JSONEncoder().encode(actions)
        let decoded = try JSONDecoder().decode([CustomSelectionAction].self, from: encoded)
        XCTAssertEqual(decoded, actions)
        XCTAssertEqual(SelectionToolbarController.size(editable: false, customCount: 0), CGSize(width: 424, height: 46))
        XCTAssertTrue(SelectionToolbarController.size(editable: false, customCount: 2).width > 424)
        XCTAssertTrue(SelectionToolbarController.size(editable: false, customCount: 3).width > SelectionToolbarController.size(editable: false, customCount: 2).width)
    }
}

@MainActor
final class DOMTests: NSObject, WKNavigationDelegate {
    private var web: WKWebView!
    private var loaded: CheckedContinuation<Void, Never>?
    private func setupPage() async {
        _ = NSApplication.shared
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 700))
        web.navigationDelegate = self
        await withCheckedContinuation { continuation in
            loaded = continuation
            web.loadHTMLString("""
            <html><body><button id="save">Save</button><p id="para">Hello <a id="link" href="#test">world</a></p>
            <input id="input" value="draft"><pre>const secret = 123</pre><div contenteditable="true">Do not edit</div>
            <span>ABC-123</span><span>hello@example.com</span><p id="cn">这是中文段落</p>
            <script>window.clicks=0;window.oldButton=document.getElementById('save');oldButton.addEventListener('click',()=>clicks++);</script>
            </body></html>
            """, baseURL: URL(string: "https://fixture.invalid/test"))
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?.resume(); loaded = nil }
    private func eval(_ script: String) async throws -> Any? { try await web.evaluateJavaScript(script) }
    private func object(_ script: String) async throws -> [String: Any] {
        let raw = try await eval(script) as! String
        return try JSONSerialization.jsonObject(with: Data(raw.utf8)) as! [String: Any]
    }
    private func apply(_ texts: [String], style: String = "replace", ticket: String = "test", indices: [Int]? = nil, revisions: [Int]? = nil, target: String = "zh-Hans") async throws -> [String: Any] {
        var p: [String: Any] = ["ticket": ticket, "url": "https://fixture.invalid/test", "style": style, "translations": texts, "targetLanguage": target]
        if let indices { p["indices"] = indices }; if let revisions { p["revisions"] = revisions }
        let data = try JSONSerialization.data(withJSONObject: p)
        return try await object(NativeDOM.apply(payloadB64: data.base64EncodedString()))
    }
    func renderToolbar(to path: String, expanded: Bool, narrow: Bool) async throws {
        await setupPage()
        _ = try await eval("document.body.style.cssText='font:17px/1.8 -apple-system;background:#f7f8fc;padding:100px 28px 28px';true")
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        _ = try await apply((capture["blocks"] as! [String]).map { "译：" + $0 })
        _ = try await eval(NativeDOM.toolbar)
        if let index = CommandLine.arguments.firstIndex(of: "--status"), index + 1 < CommandLine.arguments.count {
            let phase = CommandLine.arguments[index + 1]
            let text = phase == "reading" ? "正在读取网页…" : phase == "failed" ? "翻译失败" : "正在翻译 · 24 段 → 简体中文"
            _ = try await eval(NativeDOM.status(phase, text: text,
                detail: phase == "failed" ? "翻译服务连接超时，请检查网络后重试。" : "", url: "https://fixture.invalid/test", ticket: "test"))
        }
        if expanded { _ = try await eval("__lingo.ui.querySelector('[data-action=\"auto\"]').focus();true") }
        let frame = NSRect(x: 0, y: 0, width: narrow ? 360 : 1000, height: 430)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = web; web.frame = frame; window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(nanoseconds: 250_000_000)
        let image: NSImage = try await withCheckedThrowingContinuation { continuation in
            web.takeSnapshot(with: nil) { image, error in
                if let image { continuation.resume(returning: image) }
                else { continuation.resume(throwing: error ?? CaptureError.emptyContent("WebKit render")) }
            }
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CaptureError.emptyContent("WebKit render")
        }
        try data.write(to: URL(fileURLWithPath: path))
    }
    func testTranslationStatusOwnsRequestAndShowsRealCompletion() async throws {
        await setupPage()
        let url = "https://fixture.invalid/test"
        _ = try await eval(NativeDOM.prepare(ticket: "test", target: "zh-Hans", style: .replace))
        // The toolbar is visible before collection or a provider response exists.
        XCTAssertEqual(try await eval("!!__lingo.bar && __lingo.entries.length===0 && __lingo.ui.querySelector('.status-text').textContent==='正在读取网页…'") as? Bool, true)
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        let texts = capture["blocks"] as! [String]
        XCTAssertFalse(texts.contains("正在读取网页…"))
        _ = try await eval(NativeDOM.status("translating", text: "正在翻译", url: url, ticket: "test"))
        XCTAssertEqual(try await eval("__lingo.ui.querySelector('.status').getAttribute('aria-busy')==='true' && !__lingo.ui.querySelector('progress').hasAttribute('value')") as? Bool, true)
        _ = try await eval(NativeDOM.status("translating", text: "已处理第 1/2 块", fraction: 0.5, url: url, ticket: "test", progressOnly: true))
        XCTAssertEqual(try await eval("__lingo.ui.querySelector('progress').value") as? Double, 0.5)
        // Switching display mode before the first response must be respected.
        _ = try await eval("__lingo.setMode('inline');true")
        _ = try await apply(["保存"])
        XCTAssertEqual(try await eval("__lingo.status.phase==='translating' && oldButton.textContent==='Save · 保存'") as? Bool, true)
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"pause\"]').click();true")
        XCTAssertEqual(try await eval("__lingo.status.phase") as? String, "paused")
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"pause\"]').click();true")
        _ = try await apply(texts.map { "译" + $0 }, indices: Array(texts.indices), revisions: texts.map { _ in 0 })
        XCTAssertEqual(try await eval("__lingo.status.phase==='done' && __lingo.ui.querySelector('progress').hidden && oldButton.textContent==='Save · 译Save'") as? Bool, true)
        _ = try await eval(NativeDOM.status("translating", text: "Late progress", fraction: 1, url: url, ticket: "test", progressOnly: true))
        XCTAssertEqual(try await eval("__lingo.status.phase") as? String, "done")
        _ = try await eval("__lingo.changeLanguage('fr');true")
        let french = try await object(NativeDOM.poll)
        XCTAssertEqual(try await eval("__lingo.ui.querySelector('.status-text').textContent.includes('正在翻译为法语')") as? Bool, true)
        _ = try await eval(NativeDOM.status("failed", text: "Stale error", url: url, ticket: "test"))
        XCTAssertEqual(try await eval("__lingo.status.phase") as? String, "translating")
        let ticket = french["ticket"] as! String
        _ = try await eval(NativeDOM.languageFailure("Service timeout", url: url, ticket: ticket))
        XCTAssertEqual(try await eval("__lingo.status.phase==='failed' && __lingo.ui.querySelector('.status-detail').textContent==='Service timeout' && !__lingo.ui.querySelector('[data-action=\"language-status\"]').hidden") as? Bool, true)
        _ = try await eval(NativeDOM.prepare(ticket: "cancel-test", target: "en", style: .replace))
        _ = try await eval(NativeDOM.status("cancelled", text: "翻译已取消", url: url, ticket: "cancel-test"))
        XCTAssertEqual(try await eval("__lingo.status.phase==='cancelled' && __lingo.paused && !__lingo.active") as? Bool, true)
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"language-status\"]').click();true")
        XCTAssertEqual(try await object(NativeDOM.poll)["cmd"] as? String, "retry")
    }
    func testToolbarModesCloseAndPendingResponse() async throws {
        await setupPage()
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        let texts = capture["blocks"] as! [String]
        _ = try await apply(texts.map { "译" + $0 })
        _ = try await eval(NativeDOM.toolbar)
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"mode:original\"]').click();true")
        XCTAssertEqual(try await eval("oldButton.textContent") as? String, "Save")
        // A response issued before the mode switch must update the cache without replacing the original.
        _ = try await apply(["新Save"], indices: [0], revisions: [0])
        XCTAssertEqual(try await eval("__lingo.mode") as? String, "original")
        XCTAssertEqual(try await eval("oldButton.textContent") as? String, "Save")
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"mode:replace\"]').click();true")
        XCTAssertEqual(try await eval("oldButton.textContent") as? String, "新Save")
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"mode:inline\"]').click();true")
        XCTAssertEqual(try await eval("oldButton.textContent") as? String, "Save · 新Save")
        _ = try await eval("document.getElementById('input').value='kept draft';__lingo.ui.querySelector('[data-action=\"close\"]').click();oldButton.click();true")
        XCTAssertEqual(try await eval("!__lingo.bar && __lingo.active && __lingo.ticket==='test' && oldButton.textContent==='Save · 新Save' && clicks===1 && document.getElementById('input').value==='kept draft'") as? Bool, true)
        let poll = try await object(NativeDOM.poll)
        XCTAssertEqual(poll["cmd"] as? String, "")
        _ = try await eval(NativeDOM.toolbar)
        XCTAssertEqual(try await eval("__lingo.ui.querySelector('[data-mode=\"inline\"]').getAttribute('aria-pressed')") as? String, "true")
    }
    func testToolbarQuickCommandsAndLiveUpgrade() async throws {
        await setupPage()
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        _ = try await apply((capture["blocks"] as! [String]).map { "译" + $0 })
        _ = try await eval(NativeDOM.toolbar)
        XCTAssertEqual(try await eval("!__lingo.ui.querySelector('[data-action=\"more\"]') && !!__lingo.ui.querySelector('.modes [data-action=\"mode:inline\"]')") as? Bool, true)
        XCTAssertEqual(try await eval("__lingo.ui.querySelector('[data-action=\"pause\"]').parentElement.classList.contains('status-line') && __lingo.ui.querySelector('[data-action=\"auto\"]').parentElement.classList.contains('status-line')") as? Bool, true)
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"auto\"]').click();__lingo.ui.querySelector('[data-action=\"summary\"]').click();true")
        XCTAssertEqual(try await object(NativeDOM.poll)["cmd"] as? String, "auto:on")
        XCTAssertEqual(try await object(NativeDOM.poll)["cmd"] as? String, "summary")
        _ = try await eval(NativeDOM.updateSiteAuto(false, url: "https://fixture.invalid/test"))
        XCTAssertEqual(try await eval("__lingo.ui.querySelector('[data-action=\"auto\"]').getAttribute('aria-checked')") as? String, "false")
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"pause\"]').click();document.body.appendChild(Object.assign(document.createElement('p'),{textContent:'Deferred text'}));true")
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(try await object(NativeDOM.poll)["texts"] as? [String], [])
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"pause\"]').click();true")
        XCTAssertTrue((try await object(NativeDOM.poll)["texts"] as? [String] ?? []).contains("Deferred text"))
        // Emulate an already translated v3 page during application replacement.
        _ = try await eval("window.savedEntry=__lingo.entries[0];__lingo.version=3;true")
        _ = try await eval(NativeDOM.install)
        XCTAssertEqual(try await eval("__lingo.version===8 && __lingo.entries[0]===savedEntry && __lingo.ticket==='test' && oldButton.textContent==='译Save' && !!__lingo.bar") as? Bool, true)
        _ = try await eval("const marker=document.createElement('div');marker.dataset.lingoUi='';marker.textContent='Lingo fixture UI';document.body.appendChild(marker);true")
        let summaryInput = try await object(JS.extract(maxBlocks: 100))
        XCTAssertFalse((summaryInput["blocks"] as? [String] ?? []).contains("Lingo fixture UI"))
    }
    func testToolbarTargetLanguageAndStaleResponses() async throws {
        await setupPage()
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        _ = try await apply((capture["blocks"] as! [String]).map { "译" + $0 })
        _ = try await eval(NativeDOM.toolbar)
        XCTAssertEqual(try await eval("__lingo.ui.querySelector('select').value") as? String, "zh-Hans")
        XCTAssertEqual(try await eval("__lingo.ui.querySelector('select').options.length") as? Int, TargetLanguage.catalog.count + 1)
        _ = try await eval("__lingo.setMode('inline');const select=__lingo.ui.querySelector('select');select.value='fr';select.dispatchEvent(new Event('change',{bubbles:true}));true")
        let french = try await object(NativeDOM.poll)
        XCTAssertEqual(french["cmd"] as? String, "language:fr")
        XCTAssertEqual(french["targetLanguage"] as? String, "fr")
        XCTAssertEqual(try await eval("oldButton.textContent") as? String, "Save")
        XCTAssertEqual(try await eval("__lingo.mode") as? String, "inline")
        XCTAssertFalse((french["texts"] as! [String]).contains("译Save"))
        let stale = try await apply(["旧译文"])
        XCTAssertEqual(stale["cancelled"] as? Bool, true)
        _ = try await apply((french["texts"] as! [String]).map { "FR " + $0 }, ticket: french["ticket"] as! String,
                            indices: french["indices"] as? [Int], revisions: french["revisions"] as? [Int], target: "fr")
        XCTAssertEqual(try await eval("oldButton.textContent") as? String, "Save · FR Save")
        XCTAssertEqual(try await eval("__lingo.languagePending") as? Bool, false)
        _ = try await eval("__lingo.changeLanguage('en');__lingo.changeLanguage('ja');true")
        let latest = try await object(NativeDOM.poll)
        XCTAssertEqual(latest["cmd"] as? String, "language:ja")
        XCTAssertEqual(try await object(NativeDOM.poll)["cmd"] as? String, "")
        let wrongLanguage = try await apply(["wrong language"], ticket: latest["ticket"] as! String, indices: [0], revisions: [0], target: "en")
        XCTAssertEqual(wrongLanguage["cancelled"] as? Bool, true)
        _ = try await eval(NativeDOM.languageFailure("Fixture failure", url: "https://fixture.invalid/test", ticket: latest["ticket"] as! String))
        XCTAssertEqual(try await eval("__lingo.ui.querySelector('[data-action=\"language-status\"]').textContent") as? String, "重试")
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"language-status\"]').click();true")
        XCTAssertEqual(try await eval("__lingo.languagePending && !__lingo.paused && document.getElementById('input').value==='draft'") as? Bool, true)
        // Errors from an earlier attempt must not put a newer language request into a failed state.
        _ = try await eval(NativeDOM.languageFailure("Stale failure", url: "https://fixture.invalid/test", ticket: latest["ticket"] as! String))
        XCTAssertEqual(try await eval("__lingo.languageError") as? String, "")
    }
    func testRestorePreservesElementsListenersAndFormState() async throws {
        await setupPage()
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        let texts = capture["blocks"] as! [String]
        XCTAssertTrue(texts.contains("这是中文段落"))
        XCTAssertFalse(texts.contains("Do not edit")); XCTAssertFalse(texts.contains("ABC-123")); XCTAssertFalse(texts.contains("hello@example.com"))
        _ = try await apply(texts.map { "译：" + $0 })
        _ = try await eval("document.getElementById('input').value='new draft'; oldButton.click(); true")
        _ = try await object(NativeDOM.restore)
        let result = try await eval("document.getElementById('save')===oldButton && clicks===1 && oldButton.textContent==='Save' && document.getElementById('input').value==='new draft'") as? Bool
        XCTAssertEqual(result, true)
    }
    func testModesNeverAccumulateTranslatedText() async throws {
        await setupPage()
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        let texts = capture["blocks"] as! [String]
        for mode in ["replace", "inline", "hover", "replace"] { _ = try await apply(texts.map { "译" + $0 }, style: mode) }
        let result = try await eval("oldButton.textContent") as? String
        XCTAssertEqual(result, "译Save")
        let stale = try await apply(texts, ticket: "wrong-page")
        XCTAssertNotNil(stale["error"])
    }
    func testDynamicTextAndFailedRequestAreRetried() async throws {
        await setupPage()
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        _ = try await apply((capture["blocks"] as! [String]).map { "译" + $0 })
        _ = try await eval("oldButton.firstChild.nodeValue='Submit';document.body.appendChild(Object.assign(document.createElement('p'),{textContent:'Dynamic content'}));true")
        try await Task.sleep(nanoseconds: 50_000_000)
        let first = try await object(NativeDOM.poll)
        let second = try await object(NativeDOM.poll)
        XCTAssertEqual(first["texts"] as? [String], second["texts"] as? [String])
        XCTAssertTrue((first["texts"] as! [String]).contains("Submit"))
        XCTAssertTrue((first["texts"] as! [String]).contains("Dynamic content"))
        _ = try await apply((first["texts"] as! [String]).map { "新" + $0 }, indices: first["indices"] as? [Int], revisions: first["revisions"] as? [Int])
        let result = try await eval("oldButton.textContent") as? String
        XCTAssertEqual(result, "新Submit")
    }
    func testBlurLearningModeAndRestore() async throws {
        await setupPage()
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        let texts = capture["blocks"] as! [String]
        _ = try await apply(texts.map { "译" + $0 }, style: "blur")
        XCTAssertEqual(try await eval("document.querySelectorAll('.lingo-blur-t').length > 0") as? Bool, true)
        XCTAssertEqual(try await eval("oldButton.firstChild.nodeValue") as? String, "Save")
        XCTAssertEqual(try await eval("!!document.getElementById('lingo-blur-style')") as? Bool, true)
        _ = try await eval("document.querySelector('.lingo-blur-t').click();true")
        XCTAssertEqual(try await eval("document.querySelector('.lingo-blur-t').classList.contains('lingo-revealed')") as? Bool, true)
        let extracted = try await object(JS.extract(maxBlocks: 100))
        XCTAssertFalse((extracted["blocks"] as? [String] ?? []).contains { $0.contains("译Save") })
        _ = try await object(NativeDOM.restore)
        XCTAssertEqual(try await eval("document.querySelectorAll('.lingo-blur-t').length === 0 && !document.getElementById('lingo-blur-style') && oldButton.textContent === 'Save'") as? Bool, true)
    }
    func testToolbarMinimizeExpandAndHide() async throws {
        await setupPage()
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        _ = try await apply((capture["blocks"] as! [String]).map { "译" + $0 })
        _ = try await eval(NativeDOM.toolbar)
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"minimize\"]').click();true")
        XCTAssertEqual(try await eval("__lingo.minimized === true && __lingo.ui.querySelector('.strip').hidden === true && __lingo.ui.querySelector('.mini-wrap').hidden === false && __lingo.bar.style.right === '12px'") as? Bool, true)
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"expand\"]').click();true")
        XCTAssertEqual(try await eval("__lingo.minimized === false && __lingo.ui.querySelector('.strip').hidden === false && __lingo.ui.querySelector('.mini-wrap').hidden === true && __lingo.bar.style.left === '50%'") as? Bool, true)
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"minimize\"]').click();__lingo.ui.querySelector('.mini-close').click();true")
        XCTAssertEqual(try await eval("!__lingo.bar && __lingo.active === true") as? Bool, true)
    }
    func testReopenTranslatedPagePreservesEntries() async throws {
        await setupPage()
        let capture = try await object(NativeDOM.collect(max: 100, ticket: "test"))
        _ = try await apply((capture["blocks"] as! [String]).map { "译" + $0 })
        _ = try await eval(NativeDOM.toolbar)
        _ = try await eval("__lingo.ui.querySelector('[data-action=\"close\"]').click();true")
        XCTAssertEqual(try await eval("!__lingo.bar && __lingo.active === true") as? Bool, true)
        let reopened = try await object(NativeDOM.reopenIfTranslated(target: "zh-Hans", style: .replace))
        XCTAssertEqual(reopened["reopened"] as? Bool, true)
        XCTAssertEqual(try await eval("!!__lingo.bar && __lingo.minimized === false && oldButton.textContent === '译Save'") as? Bool, true)
        let wrongTarget = try await object(NativeDOM.reopenIfTranslated(target: "ja", style: .replace))
        XCTAssertEqual(wrongTarget["reopened"] as? Bool, false)
    }
}

@MainActor
enum RuntimeRegression {
    static var failures: [String] { RegressionLog.shared.snapshot }
    static func renderWebToolbar(to path: String, expanded: Bool, narrow: Bool) {
        _ = NSApplication.shared
        var done = false
        Task { @MainActor in
            do { try await DOMTests().renderToolbar(to: path, expanded: expanded, narrow: narrow) }
            catch { RegressionLog.shared.record(error.localizedDescription) }
            done = true
        }
        let deadline = Date().addingTimeInterval(15)
        while !done && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        if !done { RegressionLog.shared.record("Toolbar render timed out") }
        failures.forEach { print("FAIL: " + $0) }
        exit(failures.isEmpty ? 0 : 1)
    }
    static func runCLI() {
        _ = NSApplication.shared
        var done = false
        Task { @MainActor in
            do {
                let tests = RuntimeTests()
                try await tests.testClipboardSelectionRequiresFreshText()
                try tests.testWriteBackRequiresExactNonemptySelection()
                tests.testCaptionsFailureOffersSpecificRecovery()
                try await CaptionRegression.run()
                tests.testChunkingAndLanguages()
                tests.testOfficeHoverHitsAndDocumentAmbiguity()
                tests.testWorkspaceActivationTracking()
                tests.testQuickActionStatusRejectsStaleResults()
                tests.testSummaryUsesNonactivatingSidePanel()
                tests.testSelectionGesturesExcludeOrdinaryClicksAndTyping()
                tests.testSelectionToolbarDoesNotStartProcessing()
                tests.testCapsuleWindowVisibilityAndExpansion()
                tests.testSelectionPlacementStaysOnScreen()
                tests.testExplanationPanelAcceptsKeyboardFocus()
                try tests.testConversationAcceptsClipboardImages()
                tests.testOCRResultFitsWrappedTextAndScreen()
                tests.testContextProbeRouting()
                try await tests.testCapsuleFailureDoesNotOpenWorkspace()
                tests.testBrowserSwitchClassification()
                tests.testWindowReopenPreservesActivePane()
                tests.testAIAssistantWindowDoesNotOverflowAfterSending()
                tests.testAccessibilityDiagnosticMessages()
                try await tests.testScreenshotStudioRendererAndToolbar()
                try tests.testIncompleteTranslationsCannotReportSuccess()
                try await tests.testCacheDeduplicatesAndSeparatesContext()
                await tests.testPrivateModeBlocksAI()
                await tests.testLLMOnlyNoAppleFallback()
                try tests.testClipboardHistoryStoreAndHotkeys()
                try await tests.testLLMReturnsExactlyOnce()
                try await tests.testLLMRecoversDroppedBatchItems()
                try await tests.testExplanationConversationCarriesImageAndHistory()
                try await tests.testWorkspaceAssistantCarriesContextHistoryAndImage()
                try await tests.testCapabilityProbeUsesRealFeatureRequests()
                try await tests.testStreamingAssistantProducesIncrementalDeltas()
                try tests.testTranslationHistoryDeduplicatesAndCaps()
                tests.testQuickTriggerDetectors()
                try tests.testDictionaryCandidateAndJSONParsing()
                tests.testOCRSmartLineUnwrap()
                try tests.testCustomSelectionActionsRoundTrip()
                try await tests.testOfficeCopiesPreserveOriginalAndFormulas()
                try await tests.testPDFWholeFileExportAndSummaryConversation()
                let dom = DOMTests()
                try await dom.testRestorePreservesElementsListenersAndFormState()
                try await dom.testModesNeverAccumulateTranslatedText()
                try await dom.testDynamicTextAndFailedRequestAreRetried()
                try await dom.testBlurLearningModeAndRestore()
                try await dom.testToolbarMinimizeExpandAndHide()
                try await dom.testReopenTranslatedPagePreservesEntries()
                try await dom.testToolbarModesCloseAndPendingResponse()
                try await dom.testToolbarQuickCommandsAndLiveUpgrade()
                try await dom.testToolbarTargetLanguageAndStaleResponses()
                try await dom.testTranslationStatusOwnsRequestAndShowsRealCompletion()
            } catch { RegressionLog.shared.record(error.localizedDescription) }
            done = true
        }
        let deadline = Date().addingTimeInterval(40)
        while !done && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        if !done { RegressionLog.shared.record("Regression suite timed out") }
        failures.forEach { print("FAIL: " + $0) }
        print(failures.isEmpty ? "PASS: sentence captions, ASR corrections, stale translations, same-language captions, recovery, selection toolbar/gestures, floating panel placement, workspace activation tracking, runtime, cache, privacy, single LLM response, Office copies/formulas, DOM restore, modes, stale tickets and dynamic updates" : "FAIL: \(failures.count) assertions")
        exit(failures.isEmpty ? 0 : 1)
    }
}
private func XCTAssertTrue(_ value: Bool, line: Int = #line) { if !value { XCTFail("Expected true at line \(line)") } }
private func XCTAssertFalse(_ value: Bool, line: Int = #line) { if value { XCTFail("Expected false at line \(line)") } }
private func XCTAssertNotNil(_ value: Any?) { if value == nil { XCTFail("Expected non-nil") } }
private func XCTAssertEqual<T: Equatable>(_ left: T, _ right: T) { if left != right { XCTFail("\(left) != \(right)") } }
private func XCTFail(_ message: String) {
    RegressionLog.shared.record(message)
}

private final class RegressionPDFSourceView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        NSColor(calibratedRed: 0.03, green: 0.34, blue: 0.55, alpha: 1).setFill()
        CGRect(x: 48, y: 60, width: 499, height: 48).fill()
        ("Source page" as NSString).draw(at: CGPoint(x: 62, y: 72), withAttributes: [
            .font: NSFont.systemFont(ofSize: 18, weight: .semibold), .foregroundColor: NSColor.white
        ])
        NSColor.gridColor.setStroke()
        let table = NSBezierPath(rect: CGRect(x: 48, y: 108, width: 499, height: 150))
        table.move(to: CGPoint(x: 48, y: 158)); table.line(to: CGPoint(x: 547, y: 158))
        table.move(to: CGPoint(x: 48, y: 208)); table.line(to: CGPoint(x: 547, y: 208))
        table.move(to: CGPoint(x: 245, y: 108)); table.line(to: CGPoint(x: 245, y: 258))
        table.stroke()
        ("A complete PDF translation fixture.\nKeep this table and its blue header." as NSString).draw(
            with: CGRect(x: 62, y: 124, width: 465, height: 120),
            options: [.usesLineFragmentOrigin],
            attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black])
    }
}

private final class RegressionLog: @unchecked Sendable {
    static let shared = RegressionLog()
    private let lock = NSLock()
    private var values: [String] = []
    func record(_ value: String) { lock.lock(); defer { lock.unlock() }; values.append(value) }
    var snapshot: [String] { lock.lock(); defer { lock.unlock() }; return values }
}

private final class TranslationFixtureProtocol: URLProtocol {
    static var calls = 0
    static var lastRequestBody: Data?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.calls += 1
        Self.lastRequestBody = Self.requestBody(request)
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": "1. 你好\n2. 世界"]]]])
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    private static func requestBody(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open(); defer { stream.close() }
        var result = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            result.append(buffer, count: count)
        }
        return result
    }
}

/// Simulates a gateway that drops the second line from batched translations but correctly
/// handles single-line retries. The provider should recover without weakening alignment checks.
private final class RecoveringTranslationFixtureProtocol: URLProtocol {
    static var calls = 0
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "recovery.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.calls += 1
        let body = Self.requestBody(request)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let messages = body["messages"] as? [[String: Any]] ?? []
        let user = messages.last?["content"] as? String ?? ""
        let content: String
        if user.contains("\n2. ") {
            content = "1. 甲"
        } else if user.contains("Alpha") {
            content = "1. 甲"
        } else {
            content = "1. 乙"
        }
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    private static func requestBody(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open(); defer { stream.close() }
        var result = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            result.append(buffer, count: count)
        }
        return result
    }
}

private final class CapabilityFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "capability.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let body = Self.requestBody(request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let messages = body["messages"] as? [[String: Any]] ?? []
        let content: String
        if body["response_format"] != nil { content = "{\"status\":\"STRUCTURED_OK\"}" }
        else if body["thinking"] != nil { content = "THINKING_OK" }
        else if messages.last?["content"] is [[String: Any]] { content = "red" }
        else { content = "TEXT_OK" }
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    private static func requestBody(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open(); defer { stream.close() }
        var result = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            result.append(buffer, count: count)
        }
        return result
    }
}

private final class StreamingFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stream.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let sse = [
            "data: {\"choices\":[{\"delta\":{\"content\":\"流式\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\"输出\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\"正常\"}}]}\n\n",
            "data: [DONE]\n\n"
        ].joined().data(using: .utf8)!
        client?.urlProtocol(
            self,
            didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                        headerFields: ["Content-Type": "text/event-stream"])!,
            cacheStoragePolicy: .notAllowed
        )
        client?.urlProtocol(self, didLoad: sse)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
