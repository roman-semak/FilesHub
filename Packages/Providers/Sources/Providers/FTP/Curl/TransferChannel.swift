import Foundation

/// A bounded queue of byte chunks between a curl transfer thread, which may block, and async
/// Swift code, which must suspend instead. Downloads: curl `putBlocking`s, Swift `take`s.
/// Uploads: Swift `put`s, curl `takeBlocking`s. The bound gives back-pressure, so neither side
/// buffers a whole file in memory.
///
/// `@unchecked Sendable`: all state is guarded by `condition`, and the async side never holds
/// the lock across a suspension (it only parks a continuation while holding it).
final class TransferChannel: @unchecked Sendable {
    private let condition = NSCondition()
    private let capacity: Int
    private var chunks: [Data] = []
    private var finished = false
    private var failure: (any Error)?
    private var cancelled = false
    private var waiter: CheckedContinuation<Void, Never>?

    init(capacity: Int = 8) {
        self.capacity = max(1, capacity)
    }

    // MARK: Blocking side (curl's thread)

    /// Adds a chunk, blocking while the channel is full. `false` = the other side cancelled.
    func putBlocking(_ data: Data) -> Bool {
        condition.lock()
        while chunks.count >= capacity, !cancelled {
            condition.wait()
        }
        guard !cancelled else {
            condition.unlock()
            return false
        }
        chunks.append(data)
        let resume = takeWaiter()
        condition.unlock()
        resume?.resume()
        return true
    }

    /// Takes a chunk, blocking while empty. `nil` = the producer finished or the channel was cancelled.
    func takeBlocking() -> Data? {
        condition.lock()
        while chunks.isEmpty, !finished, !cancelled {
            condition.wait()
        }
        let data = cancelled || chunks.isEmpty ? nil : chunks.removeFirst()
        let resume = takeWaiter()
        condition.unlock()
        resume?.resume()
        return data
    }

    // MARK: Either side

    /// The producer is done (optionally with an error). Remaining chunks can still be taken.
    func finish(throwing error: (any Error)? = nil) {
        update {
            finished = true
            failure = failure ?? error
        }
    }

    /// Stops both sides: blocked calls return, later calls fail.
    func cancel() {
        update { cancelled = true }
    }

    var isCancelled: Bool {
        condition.withLock { cancelled }
    }

    // MARK: Async side (Swift tasks)

    /// Takes the next chunk; `nil` at the end. Throws the producer's error or `CancellationError`.
    func take() async throws -> Data? {
        while true {
            let result: Result<Data?, any Error>? = condition.withLock {
                if !chunks.isEmpty {
                    let data = chunks.removeFirst()
                    condition.broadcast()
                    return .success(data)
                }
                if cancelled {
                    return .failure(CancellationError())
                }
                if finished {
                    return failure.map { .failure($0) } ?? .success(nil)
                }
                return nil
            }
            if let result {
                return try result.get()
            }
            await park { !self.chunks.isEmpty || self.finished || self.cancelled }
        }
    }

    /// Adds a chunk, suspending while full. Throws if the consumer finished or the channel was cancelled.
    func put(_ data: Data) async throws {
        while true {
            let result: Result<Bool, any Error> = condition.withLock {
                if cancelled {
                    return .failure(CancellationError())
                }
                if finished {
                    return .failure(failure ?? CancellationError())
                }
                guard chunks.count < capacity else { return .success(false) }
                chunks.append(data)
                condition.broadcast()
                return .success(true)
            }
            if try result.get() {
                return
            }
            await park { self.chunks.count < self.capacity || self.finished || self.cancelled }
        }
    }

    /// Suspends until the other side changes the state (checked under the lock to avoid a lost wake-up).
    private func park(until ready: @escaping () -> Bool) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow = condition.withLock {
                if ready() {
                    return true
                }
                waiter = continuation
                return false
            }
            if resumeNow {
                continuation.resume()
            }
        }
    }

    private func update(_ change: () -> Void) {
        condition.lock()
        change()
        condition.broadcast()
        let resume = takeWaiter()
        condition.unlock()
        resume?.resume()
    }

    /// Must be called with the lock held. Every state change also wakes blocked curl threads.
    private func takeWaiter() -> CheckedContinuation<Void, Never>? {
        condition.broadcast()
        defer { waiter = nil }
        return waiter
    }
}
