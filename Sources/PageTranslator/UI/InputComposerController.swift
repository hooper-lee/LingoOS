import AppKit
import SwiftUI

/// Writing mode: in any input box, write Chinese (or anything), press ⌥↩, get intent-aware
/// translation in the target language with tone control, then insert it back in place.
@MainActor
final class InputComposerController: NSObject {

    static let shared = InputComposerController()

    enum Tone: String, CaseIterable, Identifiable {
        case natural = "自然"
        case business = "商务"
        case polite = "礼貌"
        case concise = "简洁"
        case support = "客服"
        var id: String { rawValue }
        var promptHint: String {
            switch self {
            case .natural: return "natural, conversational"
            case .business: return "professional business correspondence"
            case .polite: return "courteous and diplomatic"
            case .concise: return "as concise as possible without losing meaning"
            case .support: return "customer-support tone, helpful and reassuring"
            }
        }
    }

    private var panel: NSPanel?
    private var statusToken: UUID?
    private var activeModel: ComposerModel?
    private var focusedElement: AXUIElement?
    private var writeSession: WriteBackSession?
    private var composeTask: Task<Void, Never>?

    func start() {
        composeTask?.cancel()
        let id = QuickActionStatus.shared.begin("输入翻译", detail: "读取当前输入框…")
        statusToken = id
        guard Permissions.accessibilityGranted else {
            QuickActionStatus.shared.fail(id, message: "需要辅助功能权限，请授权后重新输入翻译。")
            Permissions.requestAccessibility(); return
        }
        writeSession = WriteBackSession()
        guard let element = Self.focusedInputElement(),
              let value = Self.value(of: element),
              !value.trimmingCharacters(in: .whitespaces).isEmpty else {
            AppState.shared.notes = ["输入翻译：当前焦点不是有内容的输入框。先点进输入框写点内容再按 ⌥↩。"]
            QuickActionStatus.shared.fail(id, message: "请先在原应用点进输入框并写好内容，再点击输入翻译。")
            AppState.shared.capsuleExpanded = true
            CapsuleController.shared.sync()
            return
        }
        focusedElement = element
        let model = ComposerModel(source: value)
        activeModel = model
        let panel = ensurePanel()
        (panel.contentViewController as? NSHostingController<AnyView>)?.rootView =
            AnyView(ComposerCardView(model: model)
                .environmentObject(AppSettings.shared))
        positionNearCursor(panel)
        panel.orderFrontRegardless()
        composeTask?.cancel()
        composeTask = Task { await compose(model: model) }
    }

    func compose(model: ComposerModel) async {
        let id = QuickActionStatus.shared.begin("输入翻译")
        statusToken = id
        model.state = .loading
        let settings = AppSettings.shared
        let target = TargetLanguage.find(settings.writingLanguageCode) ?? settings.targetLanguage
        let generation = UUID()
        model.generation = generation
        model.error = nil
        model.targetName = target.name
        do {
            let output: String
            if model.tone == .natural {
                output = try await TranslateRouter.translate(texts: [model.source], source: nil, target: target,
                    preferred: settings.providerID, fallbackToApple: settings.fallbackToApple,
                    config: settings.providerConfig).texts.first ?? ""
            } else {
                output = try await OpenAICompatibleProvider().compose(
                    model.source, tone: model.tone, target: target, config: settings.providerConfig)
            }
            guard model.generation == generation, !Task.isCancelled else { return }
            model.output = output
            model.state = .done
            QuickActionStatus.shared.finish(id, result: output) { [weak self] in self?.panel?.orderFrontRegardless() }
        } catch {
            guard model.generation == generation, !Task.isCancelled else { return }
            QuickActionStatus.shared.fail(id, message: error.localizedDescription)
            model.error = error.localizedDescription
            model.state = .failed
        }
    }

    func insert(model: ComposerModel) {
        guard let session = writeSession else { return }
        Task {
            do { try await session.write(model.output, mode: .replaceInput); hide() }
            catch { model.error = error.localizedDescription; model.state = .failed }
        }
    }
    func hide() {
        composeTask?.cancel(); activeModel?.generation = UUID()
        QuickActionStatus.shared.cancel(statusToken); panel?.orderOut(nil)
    }

    // MARK: - AX helpers

    static func focusedInputElement() -> AXUIElement? {
        guard Permissions.accessibilityGranted,
              let app = AppleScriptRunner.frontmostApp() else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              CFGetTypeID(focused as AnyObject) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeBitCast(focused as AnyObject, to: AXUIElement.self)
        var role: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        let roleString = role as? String ?? ""
        let writable = ["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox", "AXWebArea"]
        guard writable.contains(roleString) else { return nil }
        return element
    }

    static func value(of element: AXUIElement) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 240),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: AnyView(EmptyView()))
        self.panel = panel
        return panel
    }

    private func positionNearCursor(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let size = NSSize(width: 420, height: 360)
        var origin = NSPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height - 16)
        if let visible = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            if origin.y < visible.minY { origin.y = mouse.y + 20 }
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

@MainActor
final class ComposerModel: ObservableObject {
    let source: String
    var generation = UUID()
    @Published var tone: InputComposerController.Tone = .natural
    @Published var output: String = ""
    @Published var targetName: String = ""
    @Published var error: String?
    @Published var state: State = .idle
    enum State { case idle, loading, done, failed }
    init(source: String) { self.source = source }
}

/// Writing-mode card: source, tone pills, intent-translated output, insert/copy.
struct ComposerCardView: View {
    @ObservedObject var model: ComposerModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(model.source)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
                Spacer()
                Button { InputComposerController.shared.hide() } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                ForEach(InputComposerController.Tone.allCases) { tone in
                    Button {
                        model.tone = tone
                        Task { await InputComposerController.shared.compose(model: model) }
                    } label: {
                        Text(tone.rawValue)
                            .font(.system(size: 11, weight: model.tone == tone ? .semibold : .regular))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(model.tone == tone ? Color.blue : Color.blue.opacity(0.10)))
                            .foregroundStyle(model.tone == tone ? .white : .blue)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text("→ \(model.targetName)")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            Divider()

            switch model.state {
            case .idle, .loading:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("意图翻译中…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            case .failed:
                Text(model.error ?? "失败").font(.system(size: 12)).foregroundStyle(.orange)
            case .done:
                Text(model.output)
                    .font(.system(size: 14, weight: .medium))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button {
                    InputComposerController.shared.insert(model: model)
                } label: {
                    Text("插入")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.blue))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(model.state != .done || model.output.isEmpty)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.output, forType: .string)
                } label: {
                    Text("复制").font(.system(size: 12)).foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
                .disabled(model.state != .done || model.output.isEmpty)
                Button {
                    Task { await InputComposerController.shared.compose(model: model) }
                } label: {
                    Text("重译").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 420)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
    }
}
