import SwiftUI

/// Status belongs to the latest quick action; an older request cannot replace its result.
@MainActor
final class QuickActionStatus: ObservableObject {
    static let shared = QuickActionStatus()
    enum Phase { case idle, running, ready, failed, cancelled }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var title = "当前应用快捷翻译"
    @Published private(set) var detail = "选中文字或聚焦输入框，再点击操作。"
    @Published private(set) var result = ""
    @Published private(set) var reopenTitle = "打开结果浮层"
    private var token = UUID()
    private var reopen: (() -> Void)?
    var busy: Bool { phase == .running }
    var canReopen: Bool { reopen != nil && phase == .ready }

    @discardableResult
    func begin(_ title: String, detail: String = "正在翻译…") -> UUID {
        token = UUID(); self.title = title; self.detail = detail
        result = ""; reopen = nil; reopenTitle = "打开结果浮层"; phase = .running
        return token
    }
    func updateProgress(_ id: UUID, detail: String) {
        guard id == token, phase == .running else { return }
        self.detail = detail
    }
    func finish(_ id: UUID, result: String, detail: String = "操作完成 · 点击展开查看结果",
                reopenTitle: String = "打开结果浮层", reopen: (() -> Void)? = nil) {
        guard id == token, phase == .running else { return }
        self.result = result; self.reopen = reopen; self.reopenTitle = reopenTitle
        self.detail = detail; phase = .ready
    }
    func fail(_ id: UUID, message: String) {
        guard id == token, phase == .running else { return }
        detail = message; phase = .failed
    }
    func cancel(_ id: UUID?) {
        guard id == token, phase == .running else { return }
        phase = .cancelled; detail = "已取消，可以重新开始。"
    }
    func showResult() { reopen?() }
}
