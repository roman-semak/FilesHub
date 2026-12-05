/// A pause switch the engine checks between steps and between chunks (ADR 0005).
///
/// Pausing is cooperative: work already handed to a provider (one native copy, one chunk) finishes,
/// then the operation waits in ``waitIfPaused()`` until ``resume()`` or cancellation.
public actor PauseGate {
    private var paused = false
    private var waiters: [Int: CheckedContinuation<Void, Error>] = [:]
    private var nextWaiter = 0

    /// Creates an open gate.
    public init() {}

    /// Whether the gate is closed.
    public var isPaused: Bool {
        paused
    }

    /// Closes the gate: the operation stops at its next check.
    public func pause() {
        paused = true
    }

    /// Opens the gate and wakes every waiting task.
    public func resume() {
        paused = false
        let continuations = waiters.values
        waiters.removeAll()
        for continuation in continuations {
            continuation.resume()
        }
    }

    /// Returns at once when open; otherwise waits for ``resume()``.
    /// Throws `CancellationError` if the waiting task is cancelled.
    public func waitIfPaused() async throws {
        guard paused else { return }
        let id = nextWaiter
        nextWaiter += 1
        // The cancellation handler runs on whatever thread cancels the task, so it hops back onto
        // the actor. If it arrives before the continuation is stored, the `isCancelled` check
        // below catches it instead.
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.park(continuation, id: id)
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func park(_ continuation: CheckedContinuation<Void, Error>, id: Int) {
        if Task.isCancelled || !paused {
            // Cancelled before we got here, or resumed in between.
            if Task.isCancelled {
                continuation.resume(throwing: CancellationError())
            } else {
                continuation.resume()
            }
        } else {
            waiters[id] = continuation
        }
    }

    private func cancelWaiter(_ id: Int) {
        waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
}
