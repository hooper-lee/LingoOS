import Foundation
import AppKit

/// Decides *how* to grab the current page, and does it.
struct CaptureRouter: Sendable {

    /// Which app is currently in front.
    struct FrontApp: Sendable {
        let name: String
        let bundleID: String
        let browser: BrowserProfile?
    }

    static func frontApp() -> FrontApp? {
        guard let app = AppleScriptRunner.frontmostApp() else { return nil }
        let profile = BrowserProfile.profile(for: app.bundleIdentifier)
        return FrontApp(
            name: app.localizedName ?? "未知应用",
            bundleID: app.bundleIdentifier ?? "",
            browser: profile
        )
    }

    /// Which browser should receive script commands right now.
    ///
    /// Order: the frontmost app (if it is a browser) → the last app the user activated (covers
    /// "I clicked 执行 inside PageTranslator's own window") → any running scriptable browser.
    static func targetBrowser() -> BrowserProfile? {
        if let front = BrowserScriptCapture.profileForFrontmostApp() { return front }
        if let last = LastActiveAppTracker.shared.last,
           let profile = BrowserProfile.profile(for: last.bundleIdentifier),
           profile.supportsJavaScript {
            return profile
        }
        // Deliberately NO "any running browser" fallback: a background Chrome must not steal
        // the action away from the app the user is actually looking at (WPS bug).
        return nil
    }

    /// Capture with the best available strategy.
    ///
    /// - Parameter force: overrides the automatic choice (used by the OCR hotkey).
    static func capture(preference: CapturePreference,
                        maxBlocks: Int,
                        force: CaptureKind? = nil) async throws -> CapturedPage {

        let kind = force ?? recommendedKind(preference: preference)
        let front = frontApp() ?? targetBrowser().map { FrontApp(name: $0.displayName, bundleID: $0.bundleID, browser: $0) }

        // Office-family (and any document-based) apps: read the document file itself. Far more
        // accurate than OCR of the rendered page, and immune to custom/CEF rendering (WPS).
        if force == nil, let front,
           let document = try? await DocumentCapture.capture(frontAppName: front.name,
                                                               frontBundleID: front.bundleID,
                                                               maxBlocks: maxBlocks) {
            return document
        }

        switch kind {
        case .document:
            if let front,
               let document = try? await DocumentCapture.capture(frontAppName: front.name,
                                                                   frontBundleID: front.bundleID,
                                                                   maxBlocks: maxBlocks) {
                return document
            }
            throw CaptureError.providerUnavailable("拿不到当前文档的文件路径，已尝试辅助功能与 OCR 之外的文档直读。")
        case .browserScript:
            guard let browser = front?.browser, browser.supportsJavaScript else {
                // Not a scriptable browser -> degrade gracefully.
                return try await captureFallback(from: .browserScript, front: front, maxBlocks: maxBlocks)
            }
            let capture = BrowserScriptCapture(profile: browser)
            do {
                let page = try await capture.capture(maxBlocks: maxBlocks)
                // Canvas/virtualised apps (Feishu docs, Notion, spreadsheets…) expose only menu
                // scraps in the DOM. In auto mode, treat a near-empty capture as a miss and fall
                // through to AX/OCR instead of translating chrome noise.
                if preference == .auto, page.characterCount < 120 {
                    Log.info("browser capture too thin (\(page.characterCount) chars), falling back")
                    var fallbackPage = try await captureFallback(from: .browserScript,
                                                                 front: front,
                                                                 maxBlocks: maxBlocks,
                                                                 primaryError: CaptureError.emptyContent(browser.displayName))
                    fallbackPage.warning = "「\(browser.displayName)」的正文在画布/虚拟层中，DOM 抓不到，已自动改用\(fallbackPage.kind.displayName)。"
                    return fallbackPage
                }
                return page
            } catch let error as CaptureError {
                if case .javascriptFromAppleEventsDisabled = error {
                    // The browser's developer switch is off. Degrade to AX/OCR rather than
                    // dead-ending the user, but tell them how to unlock the full-fidelity path.
                    var page = try await captureFallback(from: .browserScript,
                                                         front: front,
                                                         maxBlocks: maxBlocks,
                                                         primaryError: error)
                    page.warning = """
                    \(browser.displayName) 未开启「允许 Apple 事件中的 JavaScript」，本次改用\(page.kind.displayName)抓取，段落结构会粗一些。
                    开启方法：\(browser.displayName) 菜单栏 → 视图 / 开发 → 开发者 → 勾选该选项；开启后可拿到完整正文并支持 ⌥⌘B 就地对照。
                    """
                    return page
                }
                Log.warn("browser capture failed: \(error.localizedDescription)")
                return try await captureFallback(from: .browserScript, front: front, maxBlocks: maxBlocks, primaryError: error)
            }

        case .accessibility:
            do {
                let page = try await AccessibilityCapture().capture(maxBlocks: maxBlocks)
                // Self-drawn / embedded-rendering apps (WPS Office, many CAD & design tools)
                // expose only their chrome in the AX tree. When AX comes back thin, prefer OCR.
                if preference == .auto,
                   let ocr = try? await OCRCapture().capture(maxBlocks: maxBlocks),
                   ocr.characterCount > max(page.characterCount * 2, 200) {
                    var richer = ocr
                    richer.warning = "「\(page.appName)」的正文不在辅助功能树中（自绘/嵌入渲染），已自动改用屏幕 OCR。"
                    return richer
                }
                return page
            } catch {
                if case CaptureError.permissionMissing = error { throw error }
                Log.warn("AX capture failed: \(error.localizedDescription)")
                return try await captureFallback(from: .accessibility, front: front, maxBlocks: maxBlocks, primaryError: error)
            }

        case .ocr:
            return try await OCRCapture().capture(maxBlocks: maxBlocks)
        }
    }

    /// Order in which we try things for a given preference.
    static func recommendedKind(preference: CapturePreference) -> CaptureKind {
        let front = frontApp() ?? targetBrowser().map { FrontApp(name: $0.displayName, bundleID: $0.bundleID, browser: $0) }
        switch preference {
        case .ocr:
            return .ocr
        case .accessibility:
            return .accessibility
        case .browserScript:
            return (front?.browser?.supportsJavaScript == true) ? .browserScript : .accessibility
        case .auto:
            if let browser = front?.browser, browser.supportsJavaScript { return .browserScript }
            return .accessibility
        }
    }

    private static func captureFallback(from failed: CaptureKind,
                                        front: FrontApp?,
                                        maxBlocks: Int,
                                        primaryError: Error? = nil) async throws -> CapturedPage {
        let order: [CaptureKind] = failed == .accessibility
            ? [.browserScript, .ocr]
            : [.accessibility, .ocr]

        var errors: [String] = primaryError.map { [$0.localizedDescription] } ?? []

        for kind in order {
            switch kind {
            case .browserScript:
                guard let browser = front?.browser, browser.supportsJavaScript else { continue }
                do { return try await BrowserScriptCapture(profile: browser).capture(maxBlocks: maxBlocks) }
                catch { errors.append(error.localizedDescription) }
            case .accessibility:
                guard Permissions.accessibilityGranted else { continue }
                do { return try await AccessibilityCapture().capture(maxBlocks: maxBlocks) }
                catch { errors.append(error.localizedDescription) }
            case .ocr:
                guard Permissions.screenRecordingGranted else { continue }
                do { return try await OCRCapture().capture(maxBlocks: maxBlocks) }
                catch { errors.append(error.localizedDescription) }
            case .document:
                if let front,
                   let document = try? await DocumentCapture.capture(frontAppName: front.name,
                                                                       frontBundleID: front.bundleID,
                                                                       maxBlocks: maxBlocks) {
                    return document
                }
                continue
            }
        }

        if let primaryError, errors.count <= 1 { throw primaryError }
        throw CaptureError.providerUnavailable(
            "所有抓取方式都失败了：\n" + errors.joined(separator: "\n"))
    }
}
