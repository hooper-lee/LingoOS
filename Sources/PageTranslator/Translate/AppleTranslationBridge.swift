import Foundation
import SwiftUI
import Translation

/// Bridges to Apple's Translation framework through the officially supported SwiftUI
/// `.translationTask` API.
///
/// Two ways exist to get a `TranslationSession`:
///
///  1. `TranslationSession(installedSource:target:)` — direct, no UI, but **only** works when the
///     offline language pack has already been downloaded.
///  2. `.translationTask(TranslationTaskConfiguration)` — hosted in a view; the system resolves
///     the pair, and if the pack is missing it offers to download it.
///
/// We prefer (1) when the pair is already installed (faster, no window churn) and fall back to
/// (2) otherwise, so the Apple backend works out of the box on a fresh machine.
@MainActor
final class AppleTranslationBridge: ObservableObject {

    static let shared = AppleTranslationBridge()

    /// Drives the `.translationTask` modifier on the (always-mounted) bridge view.
    @Published var taskConfiguration: TranslationSession.Configuration?

    private struct Pending {
        let texts: [String]
        let continuation: CheckedContinuation<[String], Error>
    }

    private var pending: Pending?
    private var generation = 0

    /// Runs one batch through the SwiftUI task. Resolves when Apple's session answers, or throws
    /// if nothing happened within `timeout` (e.g. the bridge view is not mounted).
    func translate(_ texts: [String],
                   source: Locale.Language?,
                   target: Locale.Language,
                   timeout: TimeInterval = 180) async throws -> [String] {
        guard !texts.isEmpty else { return [] }

        // A previous request is still in flight -> cancel it rather than dead-locking.
        if let stale = pending {
            stale.continuation.resume(throwing: TranslateError.badResponse("上一次 Apple 翻译请求被新请求中断"))
            pending = nil
        }

        return try await withCheckedThrowingContinuation { continuation in
            pending = Pending(texts: texts, continuation: continuation)
            generation += 1
            let thisGeneration = generation

            taskConfiguration = TranslationSession.Configuration(source: source, target: target)

            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard self.generation == thisGeneration, let waiting = self.pending else { return }
                self.pending = nil
                waiting.continuation.resume(throwing: TimeoutError.timedOut(timeout))
            }
        }
    }

    /// Called by `.translationTask` when the system hands us a live session.
    func run(session: TranslationSession) async {
        guard let request = pending else {
            Log.debug("translationTask fired with no pending request")
            return
        }
        pending = nil
        generation += 1
        taskConfiguration = nil

        do {
            // Trigger the download if the system allows it; harmless when already installed.
            try await session.prepareTranslation()
            let requests = request.texts.enumerated().map { index, text in
                TranslationSession.Request(sourceText: text, clientIdentifier: String(index))
            }
            let responses = try await session.translations(from: requests)

            var byIdentifier: [String: String] = [:]
            byIdentifier.reserveCapacity(responses.count)
            for response in responses {
                if let key = response.clientIdentifier { byIdentifier[key] = response.targetText }
            }

            var out: [String] = []
            out.reserveCapacity(request.texts.count)
            for (position, text) in request.texts.enumerated() {
                if let hit = byIdentifier[String(position)] { out.append(hit) }
                else if position < responses.count { out.append(responses[position].targetText) }
                else { out.append(text) }
            }
            request.continuation.resume(returning: out)
        } catch {
            request.continuation.resume(throwing: error)
        }
    }
}

/// Zero-size view that keeps the `.translationTask` modifier alive for the whole app lifetime.
struct TranslationBridgeView: View {
    @ObservedObject private var bridge = AppleTranslationBridge.shared

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(bridge.taskConfiguration) { session in
                await bridge.run(session: session)
            }
    }
}
