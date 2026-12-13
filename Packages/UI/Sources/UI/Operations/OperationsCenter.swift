import Foundation
import Observation
import Operations
import os

/// The window's view of its file operations: it owns the ``FileOperationQueue``, mirrors its
/// events into observable state for SwiftUI, and turns the engine's questions (conflicts, errors)
/// into sheets the user answers.
@MainActor
@Observable
public final class OperationsCenter {
    /// Operations, oldest first. Finished ones stay until ``clearFinished()``.
    public private(set) var items: [OperationItem] = []
    /// Questions waiting for the user, oldest first. The view shows the first one.
    public private(set) var questions: [OperationQuestion] = []
    /// The message of the last operation that failed, until the user dismisses it.
    public var failureMessage: String?

    /// Called when an operation ends (panes refresh, undo records it).
    @ObservationIgnored public var onFinished: (@MainActor (OperationItem) -> Void)?

    @ObservationIgnored private let queue: FileOperationQueue
    @ObservationIgnored private let proxy: ResolverProxy
    @ObservationIgnored private var answers: [UUID: Answer] = [:]
    @ObservationIgnored private var eventsTask: Task<Void, Never>?

    /// A continuation waiting for the user's answer to one question.
    private enum Answer {
        case conflict(CheckedContinuation<ConflictDecision, Never>)
        case failure(CheckedContinuation<FailureDecision, Never>)
    }

    /// Creates a center whose queue runs up to `maxConcurrent` operations at a time.
    public init(maxConcurrent: Int = 2) {
        // The queue needs a resolver before `self` exists, so a small proxy stands in and is
        // pointed back at this center right after.
        let proxy = ResolverProxy()
        self.proxy = proxy
        queue = FileOperationQueue(maxConcurrent: maxConcurrent, resolver: proxy)
        proxy.center = self
        let events = queue.events
        eventsTask = Task { [weak self] in
            for await event in events {
                self?.handle(event)
            }
        }
    }

    /// Queues an operation. `title` is what the operations list shows.
    @discardableResult
    public func run(_ request: OperationRequest, title: String, policy: ConflictPolicy = .ask) async -> UUID {
        let id = await queue.enqueue(request, policy: policy)
        // This task holds `self` until the operation ends, so the center (which answers the engine's
        // questions, and which the quit check must still see) survives its window being closed.
        Task { [self] in _ = await queue.result(of: id) }
        if !items.contains(where: { $0.id == id }) {
            items.append(OperationItem(id: id, title: title))
        } else if let index = items.firstIndex(where: { $0.id == id }) {
            items[index] = OperationItem(
                id: id,
                title: title,
                state: items[index].state,
                progress: items[index].progress
            )
        }
        return id
    }

    /// Waits for an operation to finish.
    public func result(of id: UUID) async -> OperationResult {
        await queue.result(of: id)
    }

    /// Pauses a running operation.
    public func pause(_ id: UUID) {
        Task { await queue.pause(id) }
    }

    /// Resumes a paused operation.
    public func resume(_ id: UUID) {
        Task { await queue.resume(id) }
    }

    /// Cancels an operation. Questions it is waiting on are answered with "stop".
    public func cancel(_ id: UUID) {
        Task { await queue.cancel(id) }
    }

    /// Titles of the operations that are queued, running or paused. It asks the queue itself:
    /// ``items`` mirrors its events and may lag behind. An operation not listed yet has an empty title.
    func unfinishedTitles() async -> [String] {
        var ids = await queue.activeIDs
        let listed = items.compactMap { ids.remove($0.id) == nil ? nil : $0.title }
        return listed + ids.map { _ in "" }
    }

    /// Cancels everything, waits for the cleanup and starts nothing from now on (the app is quitting).
    func shutDown() async {
        await queue.shutDown()
    }

    /// Removes finished operations from the list.
    public func clearFinished() {
        items.removeAll { !$0.isActive }
    }

    /// `true` while any operation is queued or running.
    public var hasActiveOperations: Bool {
        items.contains(where: \.isActive)
    }

    /// Overall progress of the active operations, 0…1, or `nil` when it isn't known yet.
    public var overallFraction: Double? {
        let active = items.filter(\.isActive)
        guard !active.isEmpty else { return nil }
        let fractions = active.compactMap(\.progress.fractionCompleted)
        guard fractions.count == active.count else { return nil }
        return fractions.reduce(0, +) / Double(fractions.count)
    }

    // MARK: Questions

    /// Answers the conflict question `id`.
    public func answer(_ id: UUID, with decision: ConflictDecision) {
        guard case let .conflict(continuation) = answers.removeValue(forKey: id) else { return }
        questions.removeAll { $0.id == id }
        continuation.resume(returning: decision)
    }

    /// Answers the failure question `id`.
    public func answer(_ id: UUID, with decision: FailureDecision) {
        guard case let .failure(continuation) = answers.removeValue(forKey: id) else { return }
        questions.removeAll { $0.id == id }
        continuation.resume(returning: decision)
    }

    func ask(_ conflict: Conflict) async -> ConflictDecision {
        let id = UUID()
        // If the operation is cancelled while the sheet is up, answer "stop" and close the sheet.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                answers[id] = .conflict(continuation)
                questions.append(OperationQuestion(id: id, kind: .conflict(conflict)))
            }
        } onCancel: {
            Task { @MainActor in self.answer(id, with: ConflictDecision(.stop)) }
        }
    }

    func ask(_ failure: ItemFailure) async -> FailureDecision {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                answers[id] = .failure(continuation)
                questions.append(OperationQuestion(id: id, kind: .failure(failure)))
            }
        } onCancel: {
            Task { @MainActor in self.answer(id, with: FailureDecision(.stop)) }
        }
    }

    // MARK: Events

    private func handle(_ event: FileOperationQueue.Event) {
        switch event {
        case let .added(id, _):
            if !items.contains(where: { $0.id == id }) {
                items.append(OperationItem(id: id, title: ""))
            }
        case let .stateChanged(id, state):
            update(id) { $0.state = state }
        case let .progress(id, progress):
            update(id) { $0.progress = progress }
        case let .finished(id, result):
            update(id) {
                $0.state = result.state
                $0.result = result
            }
            if case let .failed(error) = result.state {
                failureMessage = error.localizedDescription
                Logger.operationsUI.error("Operation failed: \(error.localizedDescription, privacy: .private)")
            }
            if let item = items.first(where: { $0.id == id }) {
                onFinished?(item)
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout OperationItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }
}

/// Forwards the engine's questions to the center on the main actor. Main-actor classes are
/// `Sendable`, and an `async` protocol requirement may be met by a main-actor method: the engine's
/// call simply hops to the main thread.
@MainActor
final class ResolverProxy: ConflictResolver {
    weak var center: OperationsCenter?

    func resolve(_ conflict: Conflict) async -> ConflictDecision {
        guard let center else { return ConflictDecision(.stop) }
        return await center.ask(conflict)
    }

    func resolve(_ failure: ItemFailure) async -> FailureDecision {
        guard let center else { return FailureDecision(.stop) }
        return await center.ask(failure)
    }
}

extension Logger {
    static let operationsUI = Logger(subsystem: "app.dualpane", category: "ui.operations")
}
