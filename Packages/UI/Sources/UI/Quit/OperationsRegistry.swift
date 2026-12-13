/// Every window's ``OperationsCenter``, so the quit check sees all their operations.
///
/// The app creates one and registers each window's center. It holds them weakly: a center with
/// unfinished operations keeps itself alive, even after its window closed.
@MainActor
public final class OperationsRegistry {
    private struct Entry {
        weak var center: OperationsCenter?
    }

    private var entries: [Entry] = []

    /// Creates an empty registry. `nonisolated` because the app delegate builds it in a property
    /// initializer, which runs in `NSObject`'s nonisolated `init`.
    public nonisolated init() {}

    /// Adds a window's center. Registering the same one again does nothing.
    public func register(_ center: OperationsCenter) {
        entries.removeAll { $0.center == nil }
        if !entries.contains(where: { $0.center === center }) {
            entries.append(Entry(center: center))
        }
    }

    /// Titles of the queued, running and paused operations of all windows.
    public func unfinishedTitles() async -> [String] {
        var titles: [String] = []
        for center in centers {
            titles += await center.unfinishedTitles()
        }
        return titles
    }

    /// Cancels the operations of all windows and waits until they have discarded their
    /// half-written files, for at most `timeout`.
    ///
    /// - Returns: `false` if some were still running when the time ran out (a hung server).
    @discardableResult
    public func shutDown(timeout: Duration) async -> Bool {
        let centers = centers
        return await Self.finishes(within: timeout) {
            // All at once: a hung window must not delay cancelling the others.
            await withTaskGroup(of: Void.self) { group in
                for center in centers {
                    group.addTask { await center.shutDown() }
                }
            }
        }
    }

    private var centers: [OperationsCenter] {
        entries.compactMap(\.center)
    }

    /// Runs `work` and waits for it at most `timeout`.
    ///
    /// Not a task group: a group only returns once all its children have, so work that ignores
    /// cancellation would block past the deadline. Here it is simply left behind.
    private static func finishes(
        within timeout: Duration,
        _ work: @escaping @MainActor () async -> Void
    ) async -> Bool {
        let (outcomes, continuation) = AsyncStream.makeStream(of: Bool.self)
        Task {
            await work()
            continuation.yield(true)
        }
        let timer = Task {
            try? await Task.sleep(for: timeout)
            continuation.yield(false)
        }
        defer { timer.cancel() }
        for await finished in outcomes {
            return finished
        }
        return false
    }
}
