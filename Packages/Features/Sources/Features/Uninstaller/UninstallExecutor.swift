import Core
import Foundation
import Operations
import os
import VFS

/// How an uninstall ended.
public struct UninstallReport: Sendable {
    /// `completed(skipped:)`, `cancelled` or `failed`, as the engine reported it.
    public var state: OperationState
    /// Items now in the Trash.
    public var trashed: [URL]
    /// Planned items that are still in place (skipped, failed, or not reached before a cancel).
    public var notTrashed: [URL]
    /// What the operation changed, for undo.
    public var journal: [JournalEntry]

    /// Whether every planned item went to the Trash.
    public var isComplete: Bool {
        notTrashed.isEmpty
    }
}

/// Runs an ``UninstallPlan`` through the operation engine (ADR 0005) as one Trash operation:
/// cancellable, with progress, item errors going to the engine's resolver, and undo through the
/// Trash journal. It never asks the engine to delete anything permanently.
public enum UninstallExecutor {
    /// Runs the request and returns its result: the UI runs it through its history (queue + undo),
    /// tests run an ``OperationRunner`` directly. It must honour task cancellation.
    public typealias Submit = @Sendable (OperationRequest) async -> OperationResult

    private static let logger = Logger(subsystem: "app.dualpane", category: "uninstaller")

    /// The Trash request for `plan` on `provider` (the local disk, where a URL's path is the
    /// provider's path).
    /// - Throws: ``UninstallerError/trashUnavailable`` when `provider` has no Trash.
    public static func request(
        for plan: UninstallPlan,
        on provider: any FileSystemProvider
    ) throws(UninstallerError) -> OperationRequest {
        guard provider.capabilities.contains(.trash), provider is any TrashingProvider else {
            throw .trashUnavailable
        }
        var paths: [VFSPath] = []
        for url in plan.items {
            guard let path = try? VFSPath(url.standardizedFileURL.path), !path.isRoot else {
                throw .invalidPath(url)
            }
            paths.append(path)
        }
        return .trash(provider, paths)
    }

    /// Runs `plan` with `submit` and reports what went to the Trash.
    public static func run(
        _ plan: UninstallPlan,
        on provider: any FileSystemProvider,
        submit: Submit
    ) async throws(UninstallerError) -> UninstallReport {
        let request = try request(for: plan, on: provider)
        let result = await submit(request)
        let trashedPaths: Set<String> = Set(result.journal.compactMap { entry in
            guard case let .trashed(path, _) = entry else { return nil }
            return path.string
        })
        let trashed = plan.items.filter { trashedPaths.contains($0.standardizedFileURL.path) }
        let notTrashed = plan.items.filter { !trashedPaths.contains($0.standardizedFileURL.path) }
        if !notTrashed.isEmpty {
            logger.notice("Uninstall left \(notTrashed.count) of \(plan.items.count) items in place")
        }
        return UninstallReport(state: result.state, trashed: trashed, notTrashed: notTrashed, journal: result.journal)
    }

    /// A ``Submit`` that runs the request with an ``OperationRunner`` in the calling task.
    public static func direct(resolver: any ConflictResolver) -> Submit {
        { request in
            await OperationRunner(request, resolver: resolver).run()
        }
    }
}
