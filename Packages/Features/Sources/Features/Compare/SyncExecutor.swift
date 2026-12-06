import Core
import Operations
import os
import VFS

/// One operation of a sync: a request for the operation engine and the conflict policy it runs with.
public struct SyncBatch: Sendable {
    /// What to run.
    public let request: OperationRequest
    /// How to answer "the destination exists". New copies use ``ConflictPolicy/skip`` (something
    /// that appeared since the compare is never overwritten); replacements use
    /// ``ConflictPolicy/overwrite``, which the user approved in the plan.
    public let policy: ConflictPolicy
    /// The plan steps this batch carries out.
    public let paths: [RelativePath]
}

/// How a sync ended.
public struct SyncReport: Sendable {
    /// `completed(skipped:)` with the total of skipped items, `cancelled`, or the first `failed`.
    public var state: OperationState
    /// Batches that finished (completed) before the end.
    public var completedBatches: Int
    /// Batches in the sync.
    public var totalBatches: Int
    /// What the finished batches changed, in order.
    public var journal: [JournalEntry]
}

/// Runs a ``SyncPlan`` through the operation engine (ADR 0005), batch by batch.
///
/// Copies run first, deletions last: if a copy fails or the user cancels, nothing has been
/// deleted yet. A batch that is cancelled or fails ends the sync; later batches never start.
/// Item errors inside a batch go to the engine's ``ConflictResolver`` (retry / skip / stop).
public enum SyncExecutor {
    /// Runs one batch and returns its result: the UI enqueues it on its operation queue, tests
    /// run an ``OperationRunner`` directly. It must honour task cancellation.
    public typealias Submit = @Sendable (SyncBatch) async -> OperationResult

    private static let logger = Logger(subsystem: "app.dualpane", category: "sync")

    /// The operations that carry out the checked steps of `plan`.
    ///
    /// Copies are grouped by direction, destination folder and new-or-replace, so a sync of many
    /// files in one folder is one operation. Deletions are one operation per side.
    public static func batches(for plan: SyncPlan, left: Location, right: Location) -> [SyncBatch] {
        let locations = (left: left, right: right)
        func provider(_ side: CompareSide) -> any FileSystemProvider {
            side == .left ? locations.left.provider : locations.right.provider
        }
        struct CopyKey: Hashable {
            let side: CompareSide
            let folder: VFSPath
            let replaces: Bool
        }
        var copyGroups: [CopyKey: [SyncAction]] = [:]
        var copyOrder: [CopyKey] = []
        var deletions: [CompareSide: [SyncAction]] = [:]
        for action in plan.includedActions {
            if action.isDeletion {
                deletions[action.side, default: []].append(action)
                continue
            }
            guard let folder = action.destinationFolder else { continue }
            let key = CopyKey(side: action.side, folder: folder, replaces: action.kind != .copy)
            if copyGroups[key] == nil {
                copyOrder.append(key)
            }
            copyGroups[key, default: []].append(action)
        }
        var batches = copyOrder.map { key in
            let actions = copyGroups[key] ?? []
            let transfer = Transfer(
                from: provider(key.side),
                items: actions.map(\.item.path),
                to: provider(key.side.other),
                folder: key.folder
            )
            return SyncBatch(
                request: .copy(transfer),
                policy: key.replaces ? .overwrite : .skip,
                paths: actions.map(\.path)
            )
        }
        for side in [CompareSide.left, .right] {
            batches += deletionBatches(deletions[side] ?? [], in: provider(side))
        }
        return batches
    }

    private static func deletionBatches(_ actions: [SyncAction], in provider: any FileSystemProvider) -> [SyncBatch] {
        let trash = actions.filter { $0.kind == .trash }
        let permanent = actions.filter { $0.kind == .deletePermanently }
        var batches: [SyncBatch] = []
        if !trash.isEmpty {
            batches.append(SyncBatch(
                request: .trash(provider, trash.map(\.item.path)),
                policy: .skip,
                paths: trash.map(\.path)
            ))
        }
        if !permanent.isEmpty {
            batches.append(SyncBatch(
                request: .delete(provider, permanent.map(\.item.path)),
                policy: .skip,
                paths: permanent.map(\.path)
            ))
        }
        return batches
    }

    /// Runs `batches` one after another with `submit`.
    ///
    /// - Parameter onBatchFinished: called after each batch with the number finished so far.
    public static func run(
        _ batches: [SyncBatch],
        submit: Submit,
        onBatchFinished: @Sendable (Int) -> Void = { _ in }
    ) async -> SyncReport {
        var report = SyncReport(
            state: .completed(skipped: 0),
            completedBatches: 0,
            totalBatches: batches.count,
            journal: []
        )
        var skipped = 0
        for batch in batches {
            guard !Task.isCancelled else {
                report.state = .cancelled
                return report
            }
            let result = await submit(batch)
            report.journal += result.journal
            switch result.state {
            case let .completed(batchSkipped):
                skipped += batchSkipped
                report.completedBatches += 1
                report.state = .completed(skipped: skipped)
                onBatchFinished(report.completedBatches)
            case .cancelled:
                report.state = .cancelled
                return report
            case let .failed(error):
                logger.error("Sync stopped: \(error.localizedDescription, privacy: .private)")
                report.state = .failed(error)
                return report
            case .queued, .running, .paused:
                // A result is always final; treat anything else as a stop, never as success.
                report.state = .cancelled
                return report
            }
        }
        return report
    }

    /// A ``Submit`` that runs each batch with an ``OperationRunner`` in the calling task, without a
    /// queue. Cancelling the task cancels the running batch.
    public static func direct(resolver: any ConflictResolver) -> Submit {
        { batch in
            await OperationRunner(batch.request, policy: batch.policy, resolver: resolver).run()
        }
    }
}
