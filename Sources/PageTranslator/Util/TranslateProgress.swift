import Foundation

/// Chunk-level progress channel: translation backends run off the main actor, the UI is on it.
///
/// Backends call `report(done:total:label:)` after each chunk; `AppState` installs a sink that
/// hops to the main actor and drives the panel's progress bar. Without this the panel showed a
/// bare spinner for ~30s on a reasoning model and read as "hung".
final class TranslateProgress: @unchecked Sendable {

    static let shared = TranslateProgress()
    /// A web request owns its progress callback even when another action starts concurrently.
    @TaskLocal static var requestSink: (@MainActor @Sendable (Double, String) async -> Void)?

    private let lock = NSLock()
    private var sink: (@MainActor (Double, String) -> Void)?

    func setSink(_ s: @escaping @MainActor (Double, String) -> Void) {
        lock.lock(); sink = s; lock.unlock()
    }

    func clear() {
        lock.lock(); sink = nil; lock.unlock()
    }

    func report(done: Int, total: Int, label: String) {
        lock.lock()
        let s = sink
        lock.unlock()
        let scoped = Self.requestSink
        guard s != nil || scoped != nil else { return }
        let fraction = total > 0 ? Double(done) / Double(total) : 0
        Task { @MainActor in
            if let scoped { await scoped(fraction, label) }
            else { s?(fraction, label) }
        }
    }
}
