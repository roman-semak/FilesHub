import Core
import Foundation
import os
import VFS

/// Runs one ``OperationRequest``: plans it, then executes the steps (ADR 0005).
///
/// It is an `actor`, so its bookkeeping (where it is, what was skipped, "apply to all" answers)
/// is never touched concurrently. Provider calls run outside the actor while it awaits them.
/// Cancel it by cancelling the task that awaits ``run()``.
public actor OperationRunner {
    let request: OperationRequest
    let policy: ConflictPolicy
    let resolver: any ConflictResolver
    let gate: PauseGate
    let meter: ProgressMeter
    let source: any FileSystemProvider
    let destination: any FileSystemProvider

    var steps: [Step] = []
    var index = 0
    /// Target folders renamed by "Keep Both": later targets under `from` go under `to`.
    var redirects: [(from: VFSPath, to: VFSPath)] = []
    /// Source paths the user skipped (or that failed and were skipped). Steps under them are
    /// skipped too, and folders containing them are not removed.
    var skippedPaths: [VFSPath] = []
    /// Folders this operation created, to keep the journal to top-level items.
    var createdFolders: Set<VFSPath> = []
    /// Answers given in advance for one target (e.g. after a fallback re-plans a "replace").
    var preDecided: [VFSPath: ConflictDecision.Action] = [:]
    var conflictAnswerForAll: ConflictDecision.Action?
    var skipAllFailures = false
    var skipped = 0
    var journal: [JournalEntry] = []

    /// - Parameters:
    ///   - policy: how to answer conflicts. ``ConflictPolicy/ask`` sends them to `resolver`.
    ///   - resolver: answers conflicts and item errors (the UI's dialogs).
    ///   - gate: lets the queue pause the operation.
    ///   - onProgress: throttled snapshots (~10 per second), from any thread.
    public init(
        _ request: OperationRequest,
        policy: ConflictPolicy = .ask,
        resolver: any ConflictResolver,
        gate: PauseGate = PauseGate(),
        onProgress: @escaping @Sendable (OperationProgress) -> Void = { _ in }
    ) {
        self.request = request
        self.policy = policy
        self.resolver = resolver
        self.gate = gate
        meter = ProgressMeter(emit: onProgress)
        (source, destination) = switch request {
        case let .copy(transfer), let .move(transfer): (transfer.source, transfer.destination)
        case let .rename(location, _), let .makeDirectory(location), let .makeFile(location):
            (location.provider, location.provider)
        case let .trash(provider, _), let .delete(provider, _): (provider, provider)
        case let .batchRename(batch): (batch.provider, batch.provider)
        case let .createArchive(job): (job.source, job.destination)
        }
    }

    /// Progress right now.
    public nonisolated var progress: OperationProgress {
        meter.snapshot
    }

    /// Plans and executes the operation. Never throws: the outcome is in the result's state.
    public func run() async -> OperationResult {
        let state: OperationState
        do {
            let meter = meter
            let plan = try await Planner { items, bytes in meter.planning(items: items, bytes: bytes) }.plan(request)
            steps = plan.steps
            meter.start(items: plan.totalItems, bytes: plan.totalBytes)
            while index < steps.count {
                try await gate.waitIfPaused()
                try Task.checkCancellation()
                let step = steps[index]
                index += 1
                try await execute(step)
            }
            state = .completed(skipped: skipped)
        } catch let error as OperationError {
            Logger.operations
                .error("\(self.request.kind.rawValue) failed: \(error.localizedDescription, privacy: .private)")
            state = .failed(error)
        } catch let error as VFSError where !Self.isCancellation(error) {
            state = .failed(.provider(error))
        } catch {
            // CancellationError, a "Stop" answer, or VFSError.cancelled.
            state = .cancelled
        }
        meter.finish()
        return OperationResult(state: state, journal: journal)
    }

    /// Runs one step, asking the resolver what to do when it fails.
    private func execute(_ step: Step) async throws {
        if let countsAsSkipped = skipDecision(for: step) {
            if countsAsSkipped {
                skipped += 1
                meter.finishItem(bytes: step.byteCount)
            }
            return
        }
        meter.setCurrent(step.displayPath)
        var outcome = StepOutcome.done
        retrying: while true {
            do {
                outcome = try await perform(step)
                break retrying
            } catch {
                let failure = try failure(from: error, step: step)
                meter.setFileBytes(0)
                switch await decide(failure) {
                case .retry: continue retrying
                case .skip: outcome = .skipped
                case .stop: throw StopRequested()
                }
                break retrying
            }
        }
        if outcome == .skipped {
            markSkipped(step)
        }
        if step.countsAsItem {
            meter.finishItem(bytes: step.byteCount)
        }
    }

    /// Turns a thrown error into an item failure, or rethrows errors that end the operation.
    private func failure(from error: any Error, step: Step) throws -> ItemFailure {
        if error is CancellationError || error is StopRequested {
            throw error
        }
        switch error {
        case let error as VFSError:
            if Self.isCancellation(error) {
                throw CancellationError()
            }
            return ItemFailure(path: step.displayPath, error: error)
        case let OperationError.provider(error):
            return ItemFailure(path: step.displayPath, error: error)
        case let error as OperationError:
            throw error
        default:
            return ItemFailure(
                path: step.displayPath,
                error: .underlying(path: step.displayPath, error: error as NSError)
            )
        }
    }

    /// `nil` to run the step; `true`/`false` to skip it and count it (or not) as a skipped item.
    private func skipDecision(for step: Step) -> Bool? {
        switch step {
        case let .removeDirectory(path):
            skippedPaths.contains { $0.hasPrefix(path) } ? false : nil
        case let .delete(item):
            skippedPaths.contains { $0.hasPrefix(item.path) } ? true : nil
        case .removeSourceFile, .makeFile, .trash, .rename, .renameCycle, .createArchive:
            nil
        case let .makeDirectory(_, source):
            source.flatMap { item in isUnderSkipped(item.path) ? true : nil }
        case let .copyFile(source, _, _), let .moveItem(source, _):
            isUnderSkipped(source.path) ? true : nil
        }
    }

    private func isUnderSkipped(_ path: VFSPath) -> Bool {
        skippedPaths.contains { path.hasPrefix($0) }
    }

    private func markSkipped(_ step: Step) {
        skipped += step.countsAsItem ? 1 : 0
        switch step {
        case let .makeDirectory(_, source):
            if let source {
                skippedPaths.append(source.path)
            }
        case let .copyFile(source, _, _), let .moveItem(source, _), let .rename(source, _),
             let .trash(source), let .delete(source):
            skippedPaths.append(source.path)
        case let .removeSourceFile(path), let .removeDirectory(path):
            skippedPaths.append(path)
        case let .renameCycle(moves):
            skippedPaths += moves.map(\.source.path)
        case .makeFile, .createArchive:
            break
        }
    }

    /// Inserts steps to run right after the current one (folder merge, cross-volume fallback).
    func insert(_ plan: Plan) {
        steps.insert(contentsOf: plan.steps, at: index)
        meter.addTotals(items: plan.totalItems, bytes: plan.totalBytes)
    }

    static func isCancellation(_ error: VFSError) -> Bool {
        if case .cancelled = error {
            return true
        }
        return false
    }
}

/// How a step ended without throwing.
enum StepOutcome {
    case done
    case skipped
}

/// The user answered "Stop" in a conflict or error dialog.
struct StopRequested: Error {}

extension Logger {
    static let operations = Logger(subsystem: "app.dualpane", category: "operations")
}
