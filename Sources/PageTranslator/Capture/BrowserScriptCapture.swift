import Foundation
import AppKit

/// A browser we know how to drive over Apple Events.
struct BrowserProfile: Sendable, Hashable {
    let bundleID: String
    let appleScriptName: String
    let displayName: String
    let dialect: Dialect

    enum Dialect: Sendable {
        /// `execute front window's active tab javascript "…"`  (Chrome & friends)
        case chromium
        /// `do JavaScript "…" in current tab of front window`  (Safari)
        case safari
    }

    static let catalog: [BrowserProfile] = [
        .init(bundleID: "com.apple.Safari",           appleScriptName: "Safari",           displayName: "Safari",        dialect: .safari),
        .init(bundleID: "com.google.Chrome",          appleScriptName: "Google Chrome",    displayName: "Chrome",        dialect: .chromium),
        .init(bundleID: "com.google.Chrome.canary",   appleScriptName: "Google Chrome Canary", displayName: "Chrome Canary", dialect: .chromium),
        .init(bundleID: "com.microsoft.edgemac",      appleScriptName: "Microsoft Edge",   displayName: "Edge",          dialect: .chromium),
        .init(bundleID: "com.brave.Browser",          appleScriptName: "Brave Browser",    displayName: "Brave",         dialect: .chromium),
        .init(bundleID: "company.thebrowser.Browser", appleScriptName: "Arc",              displayName: "Arc",           dialect: .chromium),
        .init(bundleID: "com.vivaldi.Vivaldi",        appleScriptName: "Vivaldi",          displayName: "Vivaldi",       dialect: .chromium),
        .init(bundleID: "com.operasoftware.Opera",    appleScriptName: "Opera",            displayName: "Opera",         dialect: .chromium),
        .init(bundleID: "org.mozilla.firefox",        appleScriptName: "Firefox",          displayName: "Firefox",       dialect: .chromium), // AppleScript JS unsupported -> will fall back
    ]

    static func profile(for bundleID: String?) -> BrowserProfile? {
        guard let bundleID else { return nil }
        return catalog.first { $0.bundleID == bundleID }
    }

    /// Firefox has no `execute javascript` command at all.
    var supportsJavaScript: Bool { bundleID != "org.mozilla.firefox" }
}

/// Captures page content by asking the browser itself to run JavaScript.
///
/// This is the highest-fidelity path: full DOM text, real URL, real `lang`, and it is the only
/// path that can write translations *back* into the page.
struct BrowserScriptCapture: Sendable {

    let profile: BrowserProfile
    let requestID = UUID().uuidString

    /// Builds the AppleScript source for a given payload. Exposed so it can be syntax-checked
    /// with `osacompile` outside the app (`PageTranslator --dump-applescript`).
    func scriptSource(forJavaScript js: String) -> String {
        let escaped = ScriptEscape.appleScript(js)
        switch profile.dialect {
        case .chromium:
            return """
            tell application "\(profile.appleScriptName)"
                if (count of windows) is 0 then return "__PT_NO_WINDOW__"
                set theTab to active tab of front window
                set theResult to execute theTab javascript "\(escaped)"
                if theResult is missing value then return ""
                return theResult as text
            end tell
            """
        case .safari:
            return """
            tell application "Safari"
                if (count of windows) is 0 then return "__PT_NO_WINDOW__"
                set theResult to do JavaScript "\(escaped)" in current tab of front window
                if theResult is missing value then return ""
                return theResult as text
            end tell
            """
        }
    }

    /// Runs `js` in the frontmost tab and returns the raw string result.
    func executeJavaScript(_ js: String) async throws -> String {
        let source = scriptSource(forJavaScript: js)

        let raw: String
        do {
            raw = try await AppleScriptRunner.run(source)
        } catch let AppleScriptError.executionFailed(message, code) {
            throw Self.classify(message: message, code: code, profile: profile)
        }

        if raw == "__PT_NO_WINDOW__" { throw AppleScriptError.notRunning(profile.displayName) }
        return raw
    }

    static func classify(message: String, code: Int32, profile: BrowserProfile) -> Error {
        let lower = message.lowercased()
        // 1751 / Chrome error 12: browser's "Allow JavaScript from Apple Events" toggle is OFF.
        let isJSTurnedOff = code == 1751 || code == -1751
            || lower.contains("allow javascript")
            || lower.contains("javascript from apple events")
            || lower.contains("executing javascript through applescript")
            || (lower.contains("javascript") && (lower.contains("turned off") || lower.contains("not allowed") || lower.contains("不允许") || lower.contains("关闭")))
        if isJSTurnedOff {
            return CaptureError.javascriptFromAppleEventsDisabled(profile.displayName)
        }
        // -1743: macOS Privacy -> Automation permission not granted for this browser.
        if code == -1743 || lower.contains("not authorized to send apple events") || lower.contains("发送 apple 事件") {
            return CaptureError.permissionMissing("""
            尚未授予 LingoOS 控制「\(profile.displayName)」的自动化权限。

            请打开「系统设置 → 隐私与安全性 → 自动化」，勾选 LingoOS 下的「\(profile.displayName)」，再点一次「翻译网页」。
            """)
        }
        if lower.contains("not allowed") || lower.contains("不允许") {
            return CaptureError.javascriptFromAppleEventsDisabled(profile.displayName)
        }
        if code == -600 || lower.contains("isn't running") || lower.contains("不是正在运行") {
            return CaptureError.providerUnavailable("\(profile.displayName) 没有在运行。")
        }
        return AppleScriptError.executionFailed(message, code)
    }

    /// Extracts readable content from the active tab.
    func capture(maxBlocks: Int) async throws -> CapturedPage {
        let raw = try await executeJavaScript(JS.extract(maxBlocks: maxBlocks))
        return try Self.parse(raw, profile: profile)
    }

    static func parse(_ raw: String, profile: BrowserProfile) throws -> CapturedPage {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CaptureError.emptyContent(profile.displayName)
        }
        guard let data = trimmed.data(using: .utf8) else {
            throw TranslateError.badResponse("浏览器返回的内容不是合法 UTF-8")
        }
        let payload: BrowserExtraction
        do {
            payload = try JSONDecoder().decode(BrowserExtraction.self, from: data)
        } catch {
            throw TranslateError.badResponse(String(trimmed.prefix(200)))
        }
        if let e = payload.error, !e.isEmpty {
            throw CaptureError.providerUnavailable("页面脚本返回错误：\(e)")
        }

        let strings = payload.blocks ?? []
        var blocks: [CapturedBlock] = []
        blocks.reserveCapacity(strings.count)
        for (i, t) in strings.enumerated() { blocks.append(CapturedBlock(id: i, text: t)) }

        let candidates = payload.candidates ?? strings.count
        return CapturedPage(
            kind: .browserScript,
            appName: profile.displayName,
            appBundleID: profile.bundleID,
            title: payload.title ?? "",
            url: payload.url,
            detectedLanguage: (payload.lang?.isEmpty == false) ? payload.lang : nil,
            blocks: blocks,
            truncatedTotal: max(0, candidates - strings.count)
        )
    }

    /// Applies already-computed translations back into the live page.
    func applyTranslations(_ translations: [String], style: InjectStyle, url: String,
                           ticket: String? = nil, indices: [Int]? = nil, revisions: [Int]? = nil,
                           targetLanguage: String? = nil) async throws -> Int {
        var obj: [String: Any] = ["style": style.rawValue, "translations": translations,
                                  "url": url, "ticket": ticket ?? requestID]
        if let indices { obj["indices"] = indices }
        if let revisions { obj["revisions"] = revisions }
        if let targetLanguage { obj["targetLanguage"] = targetLanguage }
        let data = try JSONSerialization.data(withJSONObject: obj, options: [])
        let json = String(data: data, encoding: .utf8) ?? "{}"
        let raw = try await executeJavaScript(NativeDOM.apply(payloadB64: ScriptEscape.base64Payload(json)))
        if let d = raw.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            if o["cancelled"] as? Bool == true { throw CancellationError() }
            if let err = o["error"] as? String { throw CaptureError.providerUnavailable("注入失败：\(err)") }
            return o["applied"] as? Int ?? 0
        }
        return 0
    }

    /// Collects the current page's blocks in preparation for injection.
    func collectForInjection(maxBlocks: Int) async throws -> CapturedPage {
        let raw = try await executeJavaScript(NativeDOM.collect(max: maxBlocks, ticket: requestID))
        if let data = raw.data(using: .utf8),
           let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any], result["cancelled"] as? Bool == true {
            throw CancellationError()
        }
        return try Self.parse(raw, profile: profile)
    }

    func restore() async throws {
        _ = try await executeJavaScript(NativeDOM.restore)
    }

    /// True when the given running app is a browser we can script.
    static func profileForFrontmostApp() -> BrowserProfile? {
        guard let app = AppleScriptRunner.frontmostApp() else { return nil }
        return BrowserProfile.profile(for: app.bundleIdentifier)
    }
}
