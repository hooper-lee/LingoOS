import Foundation
import SwiftUI
import Combine

/// Immutable, `Sendable` snapshot of everything a translation backend needs.
/// Providers run off the main actor, so they receive this instead of the settings object.
struct ProviderConfig: Sendable {
    var deepLKey: String
    var deepLUsesFreeTier: Bool
    var openAIBaseURL: String
    var openAIKey: String
    var openAIModel: String
    var glossary: String
    var llmStyle: LLMStyle
    /// Send `thinking: {type: disabled}` to reasoning models; retried without it if rejected.
    var llmDisableThinking: Bool = true
    var localOnly: Bool = false
}

enum LLMCapabilityState: String, Codable, Sendable, Equatable {
    case supported
    case unsupported
    case unknown
}

struct LLMCapabilityReport: Codable, Sendable {
    var baseURL: String
    var model: String
    var testedAt: Date
    var text: LLMCapabilityState
    var vision: LLMCapabilityState
    var structuredOutput: LLMCapabilityState
    var thinkingDisabled: LLMCapabilityState
    var details: [String: String]

    func matches(baseURL candidateBaseURL: String, model candidateModel: String) -> Bool {
        normalized(baseURL) == normalized(candidateBaseURL) &&
        model.trimmingCharacters(in: .whitespacesAndNewlines) == candidateModel.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

/// All user-facing preferences, persisted in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {

    static let shared: AppSettings = {
        migrateLegacyDefaultsIfNeeded()
        return AppSettings()
    }()

    /// The app originally shipped as `com.hooper.PageTranslator`. LingoOS uses a fresh
    /// bundle identifier so macOS TCC permissions are no longer tied to the old app's
    /// code requirement. Copy the old preference domain once before any property
    /// initializer reads `UserDefaults.standard`.
    private static func migrateLegacyDefaultsIfNeeded() {
        let currentBundleID = "com.hooper.LingoOS"
        let legacyBundleID = "com.hooper.PageTranslator"
        let marker = "lingo.didMigratePageTranslatorDefaults"

        guard Bundle.main.bundleIdentifier == currentBundleID else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: marker) else { return }

        let current = defaults.persistentDomain(forName: currentBundleID) ?? [:]
        if let legacy = defaults.persistentDomain(forName: legacyBundleID) {
            for (key, value) in legacy where current[key] == nil {
                defaults.set(value, forKey: key)
            }
        }
        defaults.set(true, forKey: marker)
    }

    private let d = UserDefaults.standard

    private enum Key {
        static let targetLanguage = "pt.targetLanguage"
        static let sourceLanguage = "pt.sourceLanguage"
        static let provider = "pt.provider"
        static let fallbackToApple = "pt.fallbackToApple"
        static let deepLKey = "pt.deepLKey"
        static let deepLFree = "pt.deepLFree"
        static let openAIBaseURL = "pt.openAIBaseURL"
        static let openAIKey = "pt.openAIKey"
        static let openAIModel = "pt.openAIModel"
        static let capturePreference = "pt.capturePreference"
        static let maxBlocks = "pt.maxBlocks"
        static let maxChars = "pt.maxChars"
        static let showPanel = "pt.showPanel"
        static let showCapsule = "pt.showCapsule"
        static let petRoaming = "pt.petRoaming"
        static let petChatter = "pt.petChatter"
        static let petVoice = "pt.petVoice"
        static let petPersona = "pt.petPersona"
        static let petChatterDelay = "pt.petChatterDelay"
        static let qwenRealtimeURL = "pt.qwenRealtimeURL"
        static let qwenRealtimeAPIKey = "pt.qwenRealtimeAPIKey"
        static let qwenRealtimeModel = "pt.qwenRealtimeModel"
        static let qwenRealtimeVoice = "pt.qwenRealtimeVoice"
        static let qwenRealtimeInstructions = "pt.qwenRealtimeInstructions"
        static let panelOpacity = "pt.panelOpacity"
        static let injectStyle = "pt.injectStyle"
        static let hotkeyPanel = "pt.hotkeyPanel"
        static let hotkeyInject = "pt.hotkeyInject"
        static let hotkeyOCR = "pt.hotkeyOCR"
        static let glossary = "pt.llmGlossary"
        static let llmStyle = "pt.llmStyle"
        static let llmNoThink = "pt.llmNoThink"
        static let llmCapabilities = "pt.llmCapabilities"
        static let summaryLanguage = "pt.summaryLanguage"
        static let tripleSpaceTranslate = "lingo.tripleSpaceTranslate"
        static let doubleCmdCTranslate = "lingo.doubleCmdCTranslate"
        static let inputBackTranslation = "lingo.inputBackTranslation"
        static let autoDictionaryMode = "lingo.autoDictionaryMode"
        static let multiEngineCompare = "lingo.multiEngineCompare"
        static let compareProviders = "lingo.compareProviders"
        static let ocrSmartUnwrap = "lingo.ocrSmartUnwrap"
        static let customSelectionActions = "lingo.customSelectionActions"
        static let capsuleStyle = "lingo.capsuleStyle"
        static let capsuleDockEdge = "lingo.capsuleDockEdge"
    }

    @Published var tripleSpaceTranslateEnabled: Bool = true {
        didSet { d.set(tripleSpaceTranslateEnabled, forKey: Key.tripleSpaceTranslate) }
    }
    @Published var doubleCmdCTranslateEnabled: Bool = true {
        didSet { d.set(doubleCmdCTranslateEnabled, forKey: Key.doubleCmdCTranslate) }
    }
    @Published var inputBackTranslationEnabled: Bool = true {
        didSet { d.set(inputBackTranslationEnabled, forKey: Key.inputBackTranslation) }
    }
    @Published var autoDictionaryMode: Bool = true {
        didSet { d.set(autoDictionaryMode, forKey: Key.autoDictionaryMode) }
    }
    @Published var multiEngineCompareEnabled: Bool = false {
        didSet { d.set(multiEngineCompareEnabled, forKey: Key.multiEngineCompare) }
    }
    @Published var compareProviderIDs: [ProviderID] = [.apple, .deepL, .openAI] {
        didSet { d.set(compareProviderIDs.map(\.rawValue), forKey: Key.compareProviders) }
    }
    @Published var ocrSmartUnwrap: Bool = true {
        didSet { d.set(ocrSmartUnwrap, forKey: Key.ocrSmartUnwrap) }
    }
    @Published var customSelectionActions: [CustomSelectionAction] = CustomSelectionAction.defaultActions {
        didSet {
            if let data = try? JSONEncoder().encode(customSelectionActions) {
                d.set(data, forKey: Key.customSelectionActions)
            }
        }
    }

    @Published var writingLanguageCode: String = UserDefaults.standard.string(forKey: "lingo.writingLanguage") ?? "en" {
        didSet { d.set(writingLanguageCode, forKey: "lingo.writingLanguage") }
    }
    @Published var localOnly: Bool = UserDefaults.standard.bool(forKey: "lingo.localOnly") {
        didSet { d.set(localOnly, forKey: "lingo.localOnly") }
    }
    // MARK: - Language

    @Published var targetLanguageCode: String = "zh-Hans" {
        didSet { d.set(targetLanguageCode, forKey: Key.targetLanguage) }
    }
    @Published var sourceLanguageCode: String = "auto" {
        didSet { d.set(sourceLanguageCode, forKey: Key.sourceLanguage) }
    }

    // MARK: - Backend

    @Published var providerID: ProviderID = .apple {
        didSet { d.set(providerID.rawValue, forKey: Key.provider) }
    }
    @Published var fallbackToApple: Bool = true {
        didSet { d.set(fallbackToApple, forKey: Key.fallbackToApple) }
    }

    // MARK: - Credentials

    @Published var deepLKey: String = "" { didSet { d.set(deepLKey, forKey: Key.deepLKey) } }
    @Published var deepLUsesFreeTier: Bool = true { didSet { d.set(deepLUsesFreeTier, forKey: Key.deepLFree) } }
    @Published var openAIBaseURL: String = "https://api.openai.com/v1" { didSet { d.set(openAIBaseURL, forKey: Key.openAIBaseURL) } }
    @Published var openAIKey: String = "" { didSet { d.set(openAIKey, forKey: Key.openAIKey) } }
    @Published var openAIModel: String = "gpt-4o-mini" { didSet { d.set(openAIModel, forKey: Key.openAIModel) } }
    @Published var glossary: String = "" { didSet { d.set(glossary, forKey: Key.glossary) } }
    @Published var llmStyle: LLMStyle = .faithful { didSet { d.set(llmStyle.rawValue, forKey: Key.llmStyle) } }
    @Published var llmDisableThinking: Bool = true { didSet { d.set(llmDisableThinking, forKey: Key.llmNoThink) } }
    @Published var llmCapabilityReport: LLMCapabilityReport? {
        didSet {
            if let report = llmCapabilityReport, let data = try? JSONEncoder().encode(report) { d.set(data, forKey: Key.llmCapabilities) }
            else { d.removeObject(forKey: Key.llmCapabilities) }
        }
    }
    @Published var summaryLanguageCode: String = "zh-Hans" { didSet { d.set(summaryLanguageCode, forKey: Key.summaryLanguage) } }

    // MARK: - Capture

    @Published var capturePreference: CapturePreference = .auto {
        didSet { d.set(capturePreference.rawValue, forKey: Key.capturePreference) }
    }
    @Published var maxBlocks: Int = 400 { didSet { d.set(maxBlocks, forKey: Key.maxBlocks) } }
    @Published var maxChars: Int = 60_000 { didSet { d.set(maxChars, forKey: Key.maxChars) } }

    // MARK: - Presentation

    @Published var showPanelAutomatically: Bool = true { didSet { d.set(showPanelAutomatically, forKey: Key.showPanel) } }
    @Published var showSelectionToolbar: Bool = UserDefaults.standard.object(forKey: "lingo.selectionToolbar") as? Bool ?? true {
        didSet { d.set(showSelectionToolbar, forKey: "lingo.selectionToolbar") }
    }
    @Published var showCapsule: Bool = true { didSet { d.set(showCapsule, forKey: Key.showCapsule) } }
    @Published var capsuleStyle: CapsuleStyle = .alien { didSet { d.set(capsuleStyle.rawValue, forKey: Key.capsuleStyle) } }
    @Published var capsuleDockEdge: CapsuleDockEdge = .trailing { didSet { d.set(capsuleDockEdge.rawValue, forKey: Key.capsuleDockEdge) } }
    @Published var petRoaming: Bool = true { didSet { d.set(petRoaming, forKey: Key.petRoaming) } }
    @Published var petChatter: Bool = true { didSet { d.set(petChatter, forKey: Key.petChatter) } }
    @Published var petVoiceEnabled: Bool = true { didSet { d.set(petVoiceEnabled, forKey: Key.petVoice) } }
    @Published var petPersona: PetPersona = .curious { didSet { d.set(petPersona.rawValue, forKey: Key.petPersona) } }
    @Published var petChatterDelayMinutes: Double = 10 {
        didSet { d.set(petChatterDelayMinutes, forKey: Key.petChatterDelay) }
    }
    @Published var qwenRealtimeURL: String = "wss://dashscope.aliyuncs.com/api-ws/v1/realtime" {
        didSet { d.set(qwenRealtimeURL, forKey: Key.qwenRealtimeURL) }
    }
    @Published var qwenRealtimeAPIKey: String = "" {
        didSet { d.set(qwenRealtimeAPIKey, forKey: Key.qwenRealtimeAPIKey) }
    }
    @Published var qwenRealtimeModel: String = "qwen-audio-3.0-realtime-plus" {
        didSet { d.set(qwenRealtimeModel, forKey: Key.qwenRealtimeModel) }
    }
    @Published var qwenRealtimeVoice: String = "longanqian" {
        didSet { d.set(qwenRealtimeVoice, forKey: Key.qwenRealtimeVoice) }
    }
    @Published var qwenRealtimeInstructions: String = "" {
        didSet { d.set(qwenRealtimeInstructions, forKey: Key.qwenRealtimeInstructions) }
    }
    @Published var panelOpacity: Double = 1.0 { didSet { d.set(panelOpacity, forKey: Key.panelOpacity) } }
    /// In-page translation defaults to in-place replacement so the page's own layout is
    /// preserved (the user's requirement); blockquote/inline remain opt-in.
    @Published var injectStyle: InjectStyle = .replace { didSet { d.set(injectStyle.rawValue, forKey: Key.injectStyle) } }

    // MARK: - Hotkeys

    @Published var hotkeyPanel: HotkeySpec = .defaultPanel { didSet { d.set(hotkeyPanel.encode(), forKey: Key.hotkeyPanel) } }
    @Published var hotkeyInject: HotkeySpec = .defaultInject { didSet { d.set(hotkeyInject.encode(), forKey: Key.hotkeyInject) } }
    @Published var hotkeyOCR: HotkeySpec = .defaultOCR { didSet { d.set(hotkeyOCR.encode(), forKey: Key.hotkeyOCR) } }

    // MARK: - Init

    private init() {
        d.register(defaults: [Key.deepLFree: true])

        targetLanguageCode = d.string(forKey: Key.targetLanguage) ?? "zh-Hans"
        sourceLanguageCode = d.string(forKey: Key.sourceLanguage) ?? "auto"
        providerID = (d.string(forKey: Key.provider)).flatMap(ProviderID.init(rawValue:)) ?? .apple
        if d.object(forKey: Key.fallbackToApple) != nil { fallbackToApple = d.bool(forKey: Key.fallbackToApple) }
        deepLKey = d.string(forKey: Key.deepLKey) ?? ""
        deepLUsesFreeTier = (d.object(forKey: Key.deepLFree) as? Bool) ?? true
        openAIBaseURL = d.string(forKey: Key.openAIBaseURL) ?? "https://api.openai.com/v1"
        openAIKey = d.string(forKey: Key.openAIKey) ?? ""
        openAIModel = d.string(forKey: Key.openAIModel) ?? "gpt-4o-mini"
        glossary = d.string(forKey: Key.glossary) ?? ""
        llmStyle = (d.string(forKey: Key.llmStyle)).flatMap(LLMStyle.init(rawValue:)) ?? .faithful
        if d.object(forKey: Key.llmNoThink) != nil { llmDisableThinking = d.bool(forKey: Key.llmNoThink) }
        llmCapabilityReport = d.data(forKey: Key.llmCapabilities).flatMap { try? JSONDecoder().decode(LLMCapabilityReport.self, from: $0) }
        summaryLanguageCode = d.string(forKey: Key.summaryLanguage) ?? "zh-Hans"
        capturePreference = (d.string(forKey: Key.capturePreference)).flatMap(CapturePreference.init(rawValue:)) ?? .auto
        maxBlocks = d.object(forKey: Key.maxBlocks) as? Int ?? 400
        maxChars = d.object(forKey: Key.maxChars) as? Int ?? 60_000
        if d.object(forKey: Key.showPanel) != nil { showPanelAutomatically = d.bool(forKey: Key.showPanel) }
        if d.object(forKey: Key.showCapsule) != nil { showCapsule = d.bool(forKey: Key.showCapsule) }
        if d.object(forKey: Key.petRoaming) != nil { petRoaming = d.bool(forKey: Key.petRoaming) }
        if d.object(forKey: Key.petChatter) != nil { petChatter = d.bool(forKey: Key.petChatter) }
        if d.object(forKey: Key.petVoice) != nil { petVoiceEnabled = d.bool(forKey: Key.petVoice) }
        petPersona = d.string(forKey: Key.petPersona).flatMap(PetPersona.init(rawValue:)) ?? .curious
        if d.object(forKey: Key.petChatterDelay) != nil {
            petChatterDelayMinutes = max(1, min(60, d.double(forKey: Key.petChatterDelay)))
        }
        qwenRealtimeURL = d.string(forKey: Key.qwenRealtimeURL) ?? "wss://dashscope.aliyuncs.com/api-ws/v1/realtime"
        qwenRealtimeAPIKey = d.string(forKey: Key.qwenRealtimeAPIKey) ?? ""
        qwenRealtimeModel = d.string(forKey: Key.qwenRealtimeModel) ?? "qwen-audio-3.0-realtime-plus"
        qwenRealtimeVoice = d.string(forKey: Key.qwenRealtimeVoice) ?? "longanqian"
        qwenRealtimeInstructions = d.string(forKey: Key.qwenRealtimeInstructions) ?? ""

        panelOpacity = d.object(forKey: Key.panelOpacity) as? Double ?? 1.0
        injectStyle = (d.string(forKey: Key.injectStyle)).flatMap(InjectStyle.init(rawValue:)) ?? .replace
        // One-time migration: the user asked for in-page translation that preserves the page's
        // own layout, so existing installs move off the block-inserting blockquote style.
        if d.object(forKey: "pt.migratedReplaceDefault") == nil {
            d.set(true, forKey: "pt.migratedReplaceDefault")
            injectStyle = .replace
        }
        hotkeyPanel = (d.string(forKey: Key.hotkeyPanel)).flatMap(HotkeySpec.decode) ?? .defaultPanel
        hotkeyInject = (d.string(forKey: Key.hotkeyInject)).flatMap(HotkeySpec.decode) ?? .defaultInject
        hotkeyOCR = (d.string(forKey: Key.hotkeyOCR)).flatMap(HotkeySpec.decode) ?? .defaultOCR

        if d.object(forKey: Key.tripleSpaceTranslate) != nil { tripleSpaceTranslateEnabled = d.bool(forKey: Key.tripleSpaceTranslate) }
        if d.object(forKey: Key.doubleCmdCTranslate) != nil { doubleCmdCTranslateEnabled = d.bool(forKey: Key.doubleCmdCTranslate) }
        if d.object(forKey: Key.inputBackTranslation) != nil { inputBackTranslationEnabled = d.bool(forKey: Key.inputBackTranslation) }
        if d.object(forKey: Key.autoDictionaryMode) != nil { autoDictionaryMode = d.bool(forKey: Key.autoDictionaryMode) }
        if d.object(forKey: Key.multiEngineCompare) != nil { multiEngineCompareEnabled = d.bool(forKey: Key.multiEngineCompare) }
        if let rawProviders = d.stringArray(forKey: Key.compareProviders) {
            compareProviderIDs = rawProviders.compactMap(ProviderID.init(rawValue:))
        }
        if d.object(forKey: Key.ocrSmartUnwrap) != nil { ocrSmartUnwrap = d.bool(forKey: Key.ocrSmartUnwrap) }
        if let actionData = d.data(forKey: Key.customSelectionActions),
           let decoded = try? JSONDecoder().decode([CustomSelectionAction].self, from: actionData) {
            customSelectionActions = decoded
        }
        capsuleStyle = d.string(forKey: Key.capsuleStyle).flatMap(CapsuleStyle.init(rawValue:)) ?? .alien
        capsuleDockEdge = d.string(forKey: Key.capsuleDockEdge).flatMap(CapsuleDockEdge.init(rawValue:)) ?? .trailing
    }

    // MARK: - Derived

    var targetLanguage: TargetLanguage {
        get { TargetLanguage.find(targetLanguageCode) ?? .init(code: "en", name: "英语", localName: "English") }
        set { targetLanguageCode = newValue.code }
    }

    /// `nil` means "auto-detect".
    var sourceLanguage: TargetLanguage? {
        get {
            guard sourceLanguageCode != "auto" else { return nil }
            return TargetLanguage.find(sourceLanguageCode)
        }
        set { sourceLanguageCode = newValue?.code ?? "auto" }
    }

    var providerConfig: ProviderConfig {
        ProviderConfig(
            deepLKey: deepLKey.trimmingCharacters(in: .whitespacesAndNewlines),
            deepLUsesFreeTier: deepLUsesFreeTier,
            openAIBaseURL: openAIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            openAIKey: openAIKey.trimmingCharacters(in: .whitespacesAndNewlines),
            openAIModel: openAIModel.trimmingCharacters(in: .whitespacesAndNewlines),
            glossary: glossary,
            llmStyle: llmStyle,
            llmDisableThinking: llmDisableThinking,
            localOnly: localOnly
        )
    }

    var currentLLMCapabilityReport: LLMCapabilityReport? {
        guard let report = llmCapabilityReport,
              report.matches(baseURL: openAIBaseURL, model: openAIModel) else { return nil }
        return report
    }
}

enum PetPersona: String, CaseIterable, Identifiable, Sendable {
    case curious
    case gentle
    case efficient
    case quiet

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .curious: return "好奇探险家"
        case .gentle: return "温柔陪伴者"
        case .efficient: return "效率搭档"
        case .quiet: return "安静观察员"
        }
    }

    func chatter(appName: String, index: Int) -> String {
        let app = appName.isEmpty ? "当前应用" : appName
        let lines: [String]
        switch self {
        case .curious:
            lines = ["在研究 \(app) 吗？我可以帮你读懂。", "这里会不会藏着一句值得翻译的话？", "我刚绕了一圈，\(app) 还在前台。"]
        case .gentle:
            lines = ["慢慢看，需要翻译时点我就好。", "我会陪你读完 \(app) 里的内容。", "休息一下也没关系，我替你守着这里。"]
        case .efficient:
            lines = ["点一下，我马上翻译 \(app)。", "遇到长内容，可以让我直接总结。", "当前目标：\(app)。随时可以开始。"]
        case .quiet:
            lines = ["我在。", "需要时点气泡。", "正在观察 \(app)。"]
        }
        return lines[index % lines.count]
    }

    func response(appName: String, index: Int) -> String {
        let app = appName.isEmpty ? "当前应用" : appName
        let lines: [String]
        switch self {
        case .curious:
            lines = ["我在呢，正在观察 \(app)。", "发现什么有意思的内容了吗？", "点旁边的气泡，我帮你读懂这里。"]
        case .gentle:
            lines = ["我在这里，慢慢来。", "需要我的时候，随时叫我。", "要不要一起看看 \(app) 里的内容？"]
        case .efficient:
            lines = ["收到，随时可以开始。", "当前目标是 \(app)，我已准备好。", "翻译、解释或总结，点气泡就能开始。"]
        case .quiet:
            lines = ["嗯。", "我在。", "准备好了。"]
        }
        return lines[index % lines.count]
    }
}

// MARK: - Supporting enums

enum CapturePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case browserScript
    case accessibility
    case ocr

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自动（推荐）"
        case .browserScript: return "优先浏览器脚本"
        case .accessibility: return "优先辅助功能"
        case .ocr: return "总是 OCR"
        }
    }

    var shortName: String {
        switch self {
        case .auto: return "自动"
        case .browserScript: return "浏览器脚本"
        case .accessibility: return "辅助功能"
        case .ocr: return "OCR"
        }
    }
}

enum InjectStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Translation inserted as a block right after the original element.
    case blockquote
    /// Original text replaced by the translation.
    case replace
    /// Inline, appended to the same paragraph.
    case inline
    /// Original untouched; hovering a block shows its translation in a tooltip.
    case hover
    /// Blurred learning translation beside source; sharpens on hover or click.
    case blur

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .replace: return "原位替换（不改变版式，推荐）"
        case .blockquote: return "段落下方对照"
        case .inline: return "行内追加"
        case .hover: return "Hover 悬停显示"
        case .blur: return "模糊学习（鼠标划过显示译文）"
        }
    }
}

enum LLMStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case faithful
    case fluent
    case academic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .faithful: return "忠实直译"
        case .fluent: return "自然流畅"
        case .academic: return "学术/技术"
        }
    }

    var promptHint: String {
        switch self {
        case .faithful: return "Keep meaning and structure as close to the source as possible."
        case .fluent: return "Produce natural, idiomatic prose that reads as if originally written in the target language."
        case .academic: return "Use a precise academic/technical register and preserve terminology exactly."
        }
    }
}

enum CapsuleStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case alien
    case pill

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .alien: return "外星人宠物"
        case .pill: return "极简胶囊"
        }
    }
}

enum CapsuleDockEdge: String, Codable, CaseIterable, Identifiable, Sendable {
    case trailing
    case leading

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .trailing: return "屏幕右侧"
        case .leading: return "屏幕左侧"
        }
    }
}
