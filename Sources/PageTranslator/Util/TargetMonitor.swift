import AppKit
import Combine

/// Live "crosshair": which app + which window/page the capture would hit RIGHT NOW.
///
/// Answers the user's question "after I move to the next page, how do I know the capture is
/// aimed at it?" without any permission: window titles come from the window-server list
/// (`CGWindowListCopyWindowInfo`), and for browsers the window title IS the page title
/// ("Translation - Wikipedia - Google Chrome").
///
/// Polled every 2.5s and surfaced in the capsule's idle line and the main window's status banner.
@MainActor
final class TargetMonitor: ObservableObject {

    static let shared = TargetMonitor()

    @Published private(set) var appName = ""
    @Published private(set) var windowTitle = ""
    /// Non-nil when the front window's title looks like an Office document we can open directly.
    @Published private(set) var documentName: String?

    enum Kind { case web, document, application }
    @Published private(set) var kind: Kind = .application
    var translateTitle: String { kind == .web ? "翻译网页" : kind == .document ? "翻译文档" : "翻译窗口" }
    var summaryTitle: String { kind == .web ? "总结网页" : kind == .document ? "总结文档" : "总结窗口" }
    var contextTitle: String { windowTitle.isEmpty ? (appName.isEmpty ? "先切到需要翻译的内容" : appName) : windowTitle }
    static func classify(bundleID: String?, title: String) -> Kind {
        if BrowserProfile.profile(for: bundleID) != nil { return .web }
        if DocumentCapture.officeBundleIDs.contains(bundleID ?? "") || DocumentCapture.filenameFromTitle(title) != nil { return .document }
        return .application
    }
    var preferredMode: RunMode { Self.preferredMode(kind: kind, documentName: documentName) }
    static func preferredMode(kind: Kind, documentName: String?) -> RunMode {
        if kind == .web { return .smart }
        return .panel
    }
    private var timer: Timer?
    private var activationObserver: AnyCancellable?

    func start() {
        timer?.invalidate()
        activationObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.tick() }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
    }

    func refresh() { tick() }

    private func tick() {
        let front = NSWorkspace.shared.frontmostApplication
        let target: NSRunningApplication? =
            (front.map { $0.activationPolicy == .regular && LastActiveAppTracker.isUserFacingApp($0) } == true)
            ? front
            : LastActiveAppTracker.shared.last
        // When we ourselves are frontmost (e.g. the expanded capsule is key) keep the previous
        // target instead of flashing "无前台应用".
        guard let target, !target.isTerminated else { appName = ""; windowTitle = ""; documentName = nil; kind = .application; return }
        appName = target.localizedName ?? ""
        let title = DocumentCapture.focusedWindowTitle(target.bundleIdentifier ?? "")
            ?? Self.topWindowTitle(pid: target.processIdentifier) ?? ""
        windowTitle = title
        documentName = title.isEmpty ? nil : DocumentCapture.filenameFromTitle(title)
        kind = Self.classify(bundleID: target.bundleIdentifier, title: title)
    }

    /// Window-server order is front to back; use the first visible content window.
    static func topWindowTitle(pid: pid_t) -> String? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard let owner = info[kCGWindowOwnerPID as String] as? pid_t, owner == pid else { continue }
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let title = info[kCGWindowName as String] as? String, !title.isEmpty else { continue }
            return title
        }
        return nil
    }
}
