import Foundation

/// Runs file operations in the background, a few at a time, and reports what happens (ADR 0005).
///
/// The UI enqueues requests and listens to ``events``. Each operation can be paused, resumed or
/// cancelled on its own. It's an `actor`: the bookkeeping of queued and running jobs is never
/// touched concurrently.
public actor FileOperationQueue {
    /// Something changed in the queue.
    public enum Event: Sendable {
        /// A request was queued.
        case added(id: UUID, kind: OperationRequest.Kind)
        /// An operation was started, paused or resumed.
        case stateChanged(id: UUID, state: OperationState)
        /// Throttled progress of a running operation.
        case progress(id: UUID, progress: OperationProgress)
        /// The operation ended. Its result says how, and what it changed (for undo).
        case finished(id: UUID, result: OperationResult)
    }

    /// The queue's events, for a single listener (the UI's operations center).
    public nonisolated let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let maxConcurrent: Int
    private let resolver: any ConflictResolver
    private var jobs: [UUID: Job] = [:]
    private var waiting: [UUID] = []
    private var results: [UUID: OperationResult] = [:]
    private var resultWaiters: [UUID: [CheckedContinuation<OperationResult, Never>]] = [:]
    private var isShutDown = false

    private struct Job {
        let request: OperationRequest
        let policy: ConflictPolicy
        let gate = PauseGate()
        var task: Task<Void, Never>?
        var isPaused = false
    }

    /// - Parameters:
    ///   - maxConcurrent: operations that may run at the same time.
    ///   - resolver: answers conflicts and errors for every operation.
    public init(maxConcurrent: Int = 2, resolver: any ConflictResolver) {
        self.maxConcurrent = max(1, maxConcurrent)
        self.resolver = resolver
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    deinit {
        continuation.finish()
    }

    /// Queues a request and returns its id. It starts as soon as a slot is free.
    @discardableResult
    public func enqueue(_ request: OperationRequest, policy: ConflictPolicy = .ask) -> UUID {
        let id = UUID()
        jobs[id] = Job(request: request, policy: policy)
        waiting.append(id)
        continuation.yield(.added(id: id, kind: request.kind))
        if isShutDown {
            cancel(id)
        } else {
            startWaitingJobs()
        }
        return id
    }

    /// Pauses a running operation at its next check point.
    public func pause(_ id: UUID) async {
        guard let job = jobs[id], job.task != nil, !job.isPaused else { return }
        jobs[id]?.isPaused = true
        await job.gate.pause()
        continuation.yield(.stateChanged(id: id, state: .paused))
    }

    /// Resumes a paused operation.
    public func resume(_ id: UUID) async {
        guard let job = jobs[id], job.isPaused else { return }
        jobs[id]?.isPaused = false
        await job.gate.resume()
        continuation.yield(.stateChanged(id: id, state: .running))
    }

    /// Cancels an operation. A queued one never starts; a running one stops at its next check
    /// point, and files that were half-written are discarded.
    public func cancel(_ id: UUID) {
        guard let job = jobs[id] else { return }
        if let task = job.task {
            task.cancel()
        } else {
            waiting.removeAll { $0 == id }
            finish(id, OperationResult(state: .cancelled, journal: []))
        }
    }

    /// Waits until the operation ends and returns its result.
    public func result(of id: UUID) async -> OperationResult {
        if let result = results[id] {
            return result
        }
        return await withCheckedContinuation { resultWaiters[id, default: []].append($0) }
    }

    /// Operations that are queued, running or paused.
    public var activeCount: Int {
        jobs.count
    }

    /// The ids of the operations that are queued, running or paused.
    public var activeIDs: Set<UUID> {
        Set(jobs.keys)
    }

    /// Cancels everything and returns once every operation has stopped and discarded its
    /// half-written files. Used before the app quits: from now on the queue starts nothing, so a
    /// caller running several operations in a row (undo, a plugin) can't start its next one.
    ///
    /// There is no time limit here; a provider stuck on a dead server can keep this waiting.
    public func shutDown() async {
        isShutDown = true
        for id in Array(jobs.keys) {
            cancel(id)
        }
        for id in Array(jobs.keys) {
            _ = await result(of: id)
        }
    }

    // MARK: Scheduling

    private func startWaitingJobs() {
        while !isShutDown, jobs.values.count(where: { $0.task != nil }) < maxConcurrent, !waiting.isEmpty {
            let id = waiting.removeFirst()
            guard let job = jobs[id] else { continue }
            let continuation = continuation
            let runner = OperationRunner(job.request, policy: job.policy, resolver: resolver, gate: job.gate) {
                continuation.yield(.progress(id: id, progress: $0))
            }
            jobs[id]?.task = Task {
                let result = await runner.run()
                self.finish(id, result)
            }
            continuation.yield(.stateChanged(id: id, state: .running))
        }
    }

    private func finish(_ id: UUID, _ result: OperationResult) {
        jobs[id] = nil
        results[id] = result
        continuation.yield(.finished(id: id, result: result))
        for waiter in resultWaiters.removeValue(forKey: id) ?? [] {
            waiter.resume(returning: result)
        }
        startWaitingJobs()
    }
}
