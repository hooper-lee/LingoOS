import Foundation
import AppKit

/// Per-site translation rules (domain → auto-translate / mode / glossary).
struct SiteRule: Codable, Identifiable, Hashable {
    var id: String { domain }
    var domain: String
    var auto: Bool = true
    var mode: InjectStyle = .replace
    var glossary: String = ""
}

enum SiteRuleStore {
    private static let key = "pt.siteRules"

    static var rules: [SiteRule] {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let rules = try? JSONDecoder().decode([SiteRule].self, from: data) else { return [] }
            return rules
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
    }

    static func rule(forURL url: String?) -> SiteRule? {
        guard let url, let host = URL(string: url)?.host else { return nil }
        let lowered = host.lowercased()
        return rules.sorted { $0.domain.count > $1.domain.count }.first { lowered == $0.domain.lowercased() || lowered.hasSuffix("." + $0.domain.lowercased()) }
    }
}

/// One foreground browser session at a time. Page tickets reject stale asynchronous writes.
@MainActor
final class WebSessionWatcher {
    static let shared = WebSessionWatcher()
    private var timer: Timer?
    private var busy = false
    private var suppressed: Set<String> = []
    private var lastURL = ""
    private var lastAttempt = Date.distantPast
    private var retryAfter = Date.distantPast
    private var enabledProfiles: Set<String> = []

    func startMonitoring() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.tick() }
        }
    }
    func start(profile: BrowserProfile) {
        enabledProfiles.insert(profile.bundleID)
        suppressed.removeAll(); startMonitoring()
    }
    func stop() {
        if !lastURL.isEmpty { suppressed.insert(lastURL) }
        // Keep the observer available for auto-translation on a different page.
    }
    var isRunning: Bool { timer != nil }

    private struct Poll: Decodable {
        var cmd: String?
        var url: String
        var active: Bool
        var ticket: String?
        var mode: String?
        var autoTranslate: Bool?
        var targetLanguage: String?
        var languagePending: Bool?
        var indices: [Int]?
        var revisions: [Int]?
        var texts: [String]?
    }
    private func tick() async {
        guard !busy, !AppState.shared.busy, Date() >= retryAfter,
              let app = AppleScriptRunner.frontmostApp(),
              let profile = BrowserProfile.profile(for: app.bundleIdentifier), profile.supportsJavaScript else { return }
        // Never ask for browser access on first launch until the user opts into web translation.
        guard AppState.shared.injectedOnURL != nil || enabledProfiles.contains(profile.bundleID) || !SiteRuleStore.rules.isEmpty else { return }
        busy = true
        defer { busy = false }
        let capture = BrowserScriptCapture(profile: profile)
        var requestContext: Poll?
        do {
            let raw = try await capture.executeJavaScript(NativeDOM.poll)
            guard let data = raw.data(using: .utf8), let poll = try? JSONDecoder().decode(Poll.self, from: data) else { return }
            requestContext = poll
            let key = profile.bundleID + "|" + poll.url
            if key != lastURL { suppressed.removeAll(); lastURL = key }
            if let cmd = poll.cmd, !cmd.isEmpty {
                switch cmd {
                case let command where command.hasPrefix("language:"):
                    if let language = TargetLanguage.find(String(command.dropFirst("language:".count))) {
                        AppSettings.shared.targetLanguage = language
                    }
                case "retry": AppState.shared.run(.inject, inCapsule: true)
                case "restore": suppressed.insert(key)
                case "ai", "summary": AppState.shared.run(.summarize, inCapsule: true)
                case "always", "auto:on", "auto:off":
                    if let host = URL(string: poll.url)?.host {
                        var rules = SiteRuleStore.rules
                        var rule = SiteRuleStore.rule(forURL: poll.url) ?? SiteRule(domain: host)
                        rule.domain = host.lowercased(); rule.auto = cmd != "auto:off"
                        if let mode = InjectStyle(rawValue: poll.mode ?? "") { rule.mode = mode }
                        rules.removeAll { $0.domain.lowercased() == rule.domain }
                        rules.append(rule)
                        SiteRuleStore.rules = rules
                        _ = try await capture.executeJavaScript(NativeDOM.updateSiteAuto(rule.auto, url: poll.url))
                    }
                default: break
                }
                if !cmd.hasPrefix("language:") { return }
            }
            if poll.ticket != nil, poll.targetLanguage == nil {
                _ = try await capture.executeJavaScript(NativeDOM.initializeLanguage(AppSettings.shared.targetLanguageCode, url: poll.url))
            }
            let auto = SiteRuleStore.rule(forURL: poll.url)?.auto ?? false
            if poll.ticket != nil, poll.autoTranslate != auto {
                _ = try await capture.executeJavaScript(NativeDOM.updateSiteAuto(auto, url: poll.url))
            }
            if !poll.active {
                if !suppressed.contains(key), let rule = SiteRuleStore.rule(forURL: poll.url), rule.auto,
                   Date().timeIntervalSince(lastAttempt) > 15 {
                    lastAttempt = Date()
                    AppSettings.shared.injectStyle = rule.mode
                    AppState.shared.run(.inject)
                }
                return
            }
            guard let texts = poll.texts, !texts.isEmpty, let indices = poll.indices,
                  let revisions = poll.revisions, let ticket = poll.ticket else { return }
            let settings = AppSettings.shared
            let target = TargetLanguage.find(poll.targetLanguage ?? "") ?? settings.targetLanguage
            var config = settings.providerConfig
            if let rule = SiteRuleStore.rule(forURL: poll.url) { config.glossary = rule.glossary + "\n" + config.glossary }
            _ = try await capture.executeJavaScript(NativeDOM.status("translating",
                text: poll.languagePending == true ? "正在翻译为\(target.name) · 本批 \(texts.count) 段" : "正在翻译新增内容 · \(texts.count) 段",
                detail: "译文会直接显示在网页中", url: poll.url, ticket: ticket))
            let result = try await TranslateProgress.$requestSink.withValue({ fraction, label in
                _ = try? await capture.executeJavaScript(NativeDOM.status("translating", text: "正在翻译 · 本批已处理\(label)",
                    fraction: fraction, url: poll.url, ticket: ticket, progressOnly: true))
            }) {
                try await TranslateRouter.translate(texts: texts, source: settings.sourceLanguage,
                target: target, preferred: settings.providerID,
                fallbackToApple: settings.fallbackToApple, config: config)
            }
            _ = try await capture.applyTranslations(result.texts, style: InjectStyle(rawValue: poll.mode ?? "") ?? .replace,
                url: poll.url, ticket: ticket, indices: indices, revisions: revisions, targetLanguage: target.code)
        } catch is CancellationError {
            // A newer selection owns the page; let the next poll process its language request.
        } catch {
            if let context = requestContext, context.active, let ticket = context.ticket {
                _ = try? await capture.executeJavaScript(NativeDOM.languageFailure(error.localizedDescription, url: context.url, ticket: ticket))
                retryAfter = .distantPast // The page is paused until the user retries or selects another language.
            } else {
                retryAfter = Date().addingTimeInterval(15)
            }
            Log.warn("网页增量翻译：\(error.localizedDescription)")
        }
    }
}
