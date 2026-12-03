import AppKit
import SwiftUI
import ApplicationServices

/// "Virtual localization pack": bilingual overlay on top of ANY app window.
///
/// Reads visible static texts plus their on-screen frames via Accessibility, translates them
/// (cached), and draws original+translation chips at the same positions in a click-through
/// overlay window. Apps whose AX tree is empty simply show nothing (OCR path stays available).
@MainActor
final class GlobalOverlayController: ObservableObject {

    static let shared = GlobalOverlayController()

    private var window: NSWindow?
    private var timer: Timer?
    private var busy = false
    @Published private(set) var labels: [OverlayLabel] = []

    struct OverlayLabel: Identifiable, Equatable {
        let id: String
        let rect: CGRect
        let source: String
        let translation: String
    }

    @Published private(set) var isRunning = false
    @Published private(set) var statusMessage = "双语覆盖 · 保持点击与滚动 · 辅助功能读取"
    private var generation = UUID()
    private var lastSignature = ""

    func toggle() { isRunning ? stop() : start() }

    func start() {
        guard timer == nil else { return }
        guard Permissions.accessibilityGranted else {
            Permissions.reportMissingAccessibility(feature: "全屏双语覆盖")
            return
        }
        let screenBounds = NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let window = NSWindow(contentRect: screenBounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentViewController = NSHostingController(rootView: GlobalOverlayView(controller: self))
        window.orderFrontRegardless()
        self.window = window
        isRunning = true
        lastSignature = ""
        generation = UUID()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.refresh() }
        }
        Task { await refresh() }
    }

    func stop() {
        isRunning = false; generation = UUID()
        lastSignature = ""
        statusMessage = "全局翻译已关闭"
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
        window = nil
        labels = []
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        guard let app = AppleScriptRunner.frontmostApp(),
              app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            labels = []
            lastSignature = ""
            return
        }

        let token = generation
        var collected = Self.collectTexts(pid: app.processIdentifier)
        if collected.isEmpty, let rect = AccessibilityCapture.frontWindowRect() {
            guard Permissions.screenRecordingGranted else {
                labels = []
                lastSignature = ""
                statusMessage = "此应用需要 OCR；使用截图翻译授权屏幕录制后可自动兼容。"
                return
            }
            window?.orderOut(nil)
            do {
                let lines = try await OCRCapture.positionedLines(rect: rect)
                collected = lines.prefix(120).map { Collected(text: $0.0, rect: $0.1) }
            } catch { statusMessage = error.localizedDescription }
            if isRunning, generation == token { window?.orderFrontRegardless() }
        }
        guard !collected.isEmpty else {
            labels = []
            lastSignature = ""
            statusMessage = "当前画面没有可翻译文字。"; return
        }
        let settings = AppSettings.shared
        let signature = Self.makeSignature(
            pid: app.processIdentifier,
            target: settings.targetLanguageCode,
            provider: settings.providerID.rawValue,
            items: collected
        )
        if signature == lastSignature && !labels.isEmpty { return }
        let sources = collected.map(\.text)
        do {
            let result = try await TranslateRouter.translate(texts: sources,
                                                             source: settings.sourceLanguage,
                                                             target: settings.targetLanguage,
                                                             preferred: settings.providerID,
                                                             fallbackToApple: settings.fallbackToApple,
                                                             config: settings.providerConfig)
            guard isRunning, generation == token, AppleScriptRunner.frontmostApp()?.processIdentifier == app.processIdentifier else { return }
            statusMessage = "正在翻译 \(app.localizedName ?? "当前应用") · \(collected.count) 处文字"
            var next: [OverlayLabel] = []
            for (index, item) in collected.enumerated() where index < result.texts.count {
                guard result.texts[index] != item.text else { continue }
                next.append(OverlayLabel(id: "\(index)-\(Int(item.rect.origin.x))-\(Int(item.rect.origin.y))",
                                         rect: item.rect,
                                         source: item.text,
                                         translation: result.texts[index]))
            }
            lastSignature = signature
            labels = next
        } catch {
            statusMessage = error.localizedDescription
            Log.warn("global overlay translate failed: \(error.localizedDescription)")
        }
    }

    private static func makeSignature(pid: pid_t, target: String, provider: String, items: [Collected]) -> String {
        let body = items.map { "\($0.text)@\(Int($0.rect.minX.rounded())):\(Int($0.rect.minY.rounded())):\(Int($0.rect.width.rounded()))" }
            .joined(separator: "|")
        return "\(pid)-\(target)-\(provider)-\(body)"
    }

    // MARK: - AX collection

    private struct Collected { let text: String; let rect: CGRect }

    private static func collectTexts(pid: pid_t) -> [Collected] {
        var out: [Collected] = []
        let appElement = AXUIElementCreateApplication(pid)
        var windows: AnyObject?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windows) == .success,
              let list = windows as? [AnyObject] else { return [] }
        for item in list.prefix(1) {
            guard CFGetTypeID(item) == AXUIElementGetTypeID() else { continue }
            walk(unsafeBitCast(item, to: AXUIElement.self), depth: 0, out: &out)
        }
        return out
    }

    private static func walk(_ element: AXUIElement, depth: Int, out: inout [Collected]) {
        guard depth < 25, out.count < 120 else { return }
        var role: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        if ["AXStaticText", "AXButton", "AXCheckBox", "AXRadioButton", "AXMenuItem", "AXHeading", "AXPopUpButton"].contains(role as? String ?? "") {
            var value: AnyObject?
            var frame: AnyObject?
            AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
            if !(value is String) { AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value) }
            if !(value is String) { AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &value) }
            AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &frame)
            if frame == nil {
                var pos: CFTypeRef?; var size: CFTypeRef?
                AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &pos)
                AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size)
                if let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() {
                    var origin = CGPoint.zero; var dimensions = CGSize.zero
                    if AXValueGetValue(unsafeBitCast(pos, to: AXValue.self), .cgPoint, &origin),
                       AXValueGetValue(unsafeBitCast(size, to: AXValue.self), .cgSize, &dimensions) {
                        var rect = CGRect(origin: origin, size: dimensions)
                        frame = AXValueCreate(.cgRect, &rect)
                    }
                }
            }
            if let text = value as? String, text.trimmingCharacters(in: .whitespaces).count >= 2,
               let frame, CFGetTypeID(frame) == AXValueGetTypeID() {
                var rect = CGRect.zero
                if AXValueGetValue(unsafeBitCast(frame, to: AXValue.self), .cgRect, &rect),
                   rect.width > 4, rect.height > 4 {
                    let clean = text.trimmingCharacters(in: .whitespaces)
                    if !out.contains(where: { $0.text == clean && $0.rect == rect }) {
                        out.append(Collected(text: clean, rect: rect))
                    }
                }
            }
        }
        var children: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
              let list = children as? [AnyObject] else { return }
        for child in list {
            guard CFGetTypeID(child) == AXUIElementGetTypeID() else { continue }
            walk(unsafeBitCast(child, to: AXUIElement.self), depth: depth + 1, out: &out)
        }
    }
}

/// Click-through bilingual chips drawn at the original texts' positions.
struct GlobalOverlayView: View {
    @ObservedObject var controller: GlobalOverlayController

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ForEach(controller.labels) { label in
                    // AX frames are bottom-left origin; SwiftUI is top-left.
                    let bounds = NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }
                    let y = bounds.maxY - (NSScreen.screens.first?.frame.maxY ?? 0) + label.rect.minY
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label.translation)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(3)
                        Text(label.source)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: 320, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(.regularMaterial)
                            .shadow(color: .black.opacity(0.14), radius: 4, y: 1)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.5)
                    )
                    .position(x: label.rect.midX - bounds.minX, y: y + label.rect.height / 2)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(false)
    }
}
