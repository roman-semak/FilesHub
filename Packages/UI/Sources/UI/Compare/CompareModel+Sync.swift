import Features
import Foundation
import Operations

/// Editing and running the sync plan.
public extension CompareModel {
    /// Checks or unchecks plan steps (checkbox, Space in the list).
    func setIncluded(_ isIncluded: Bool, for paths: [RelativePath]) {
        guard !isBusy else { return }
        plan?.setIncluded(isIncluded, for: paths)
        planVersion += 1
    }

    /// Flips the steps at `paths`: if any is unchecked, all get checked; else all get unchecked.
    func toggleIncluded(_ paths: [RelativePath]) {
        let wanted = Set(paths)
        let anyUnchecked = plan?.actions.contains { wanted.contains($0.path) && !$0.isIncluded } ?? false
        setIncluded(anyUnchecked, for: paths)
    }

    /// `true` when there is something to run and nothing else is running.
    var canSynchronize: Bool {
        !isBusy && !(plan?.includedActions.isEmpty ?? true)
    }

    /// Starts the sync, or first asks to confirm permanent deletions.
    func synchronize() {
        guard canSynchronize, let plan else { return }
        if plan.hasPermanentDeletions {
            confirmsPermanentDeletion = true
        } else {
            runSync()
        }
    }

    /// Runs the checked steps. Permanent deletions must have been confirmed already.
    func runSync() {
        confirmsPermanentDeletion = false
        guard canSynchronize, let plan, let result else { return }
        let batches = SyncExecutor.batches(for: plan, left: result.left, right: result.right)
        let total = batches.count
        phase = .syncing(done: 0, total: total)
        syncMessage = nil
        let submit = submit
        let onBatchFinished: @Sendable (Int) -> Void = { done in
            Task { @MainActor in self.showSyncProgress(done, of: total) }
        }
        task = Task { [weak self] in
            let report = await SyncExecutor.run(batches, submit: submit, onBatchFinished: onBatchFinished)
            self?.finishSync(report)
        }
    }

    private func showSyncProgress(_ done: Int, of total: Int) {
        if case .syncing = phase {
            phase = .syncing(done: done, total: total)
        }
    }

    private func finishSync(_ report: SyncReport) {
        switch report.state {
        case let .completed(skipped) where skipped > 0:
            syncMessage = String(localized: "Synchronized. Skipped items: \(skipped).", bundle: .module)
        case .completed:
            syncMessage = String(localized: "Synchronized.", bundle: .module)
        case let .failed(error):
            syncMessage = String(localized: "The sync stopped: \(error.localizedDescription)", bundle: .module)
        case .cancelled, .queued, .running, .paused:
            syncMessage = String(localized: "The sync was stopped.", bundle: .module)
        }
        // Show what the folders look like now.
        compare()
    }
}
