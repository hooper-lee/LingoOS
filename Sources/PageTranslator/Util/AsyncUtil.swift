import Foundation

/// Runs an async operation with a hard deadline so a wedged subsystem (e.g. `translationd`)
/// can never freeze the UI.
func withTimeout<T: Sendable>(
    _ seconds: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw TimeoutError.timedOut(seconds)
        }
        guard let first = try await group.next() else { throw TimeoutError.timedOut(seconds) }
        group.cancelAll()
        return first
    }
}

enum TimeoutError: LocalizedError {
    case timedOut(TimeInterval)
    var errorDescription: String? {
        switch self {
        case .timedOut(let s): return "操作超时（\(Int(s)) 秒）。"
        }
    }
}

/// `async` version of `Sequence.map` with a bounded number of in-flight tasks.
/// `onChunkDone` fires on the consuming task after each element completes (done, total).
func mapWithConcurrency<Element: Sendable, Result: Sendable>(
    _ elements: [Element],
    maxConcurrency: Int,
    onChunkDone: (@Sendable (Int, Int) -> Void)? = nil,
    transform: @escaping @Sendable (Element) async throws -> Result
) async throws -> [Result] {
    guard !elements.isEmpty else { return [] }
    var results = [Result?](repeating: nil, count: elements.count)

    try await withThrowingTaskGroup(of: (Int, Result).self) { group in
        var next = 0
        func addNext() {
            guard next < elements.count else { return }
            let index = next
            next += 1
            group.addTask {
                (index, try await transform(elements[index]))
            }
        }
        for _ in 0..<min(maxConcurrency, elements.count) { addNext() }
        var completed = 0
        for try await (index, value) in group {
            results[index] = value
            completed += 1
            onChunkDone?(completed, elements.count)
            addNext()
        }
    }

    return results.compactMap { $0 }
}
