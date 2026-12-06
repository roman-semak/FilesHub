import AppKit
import Core
import Features
import Operations

/// Batch Rename (⌃M): the sheet, and running its result through the operation queue.
public extension DualPaneViewModel {
    /// Opens the Batch Rename sheet for the selection of the pane at `side`, or for every item
    /// listed in it when nothing is selected. The cursor row always counts as selected in a pane,
    /// so "nothing selected" means at most one selected row; one item is F2's job anyway.
    func showBatchRename(from side: Side) {
        let pane = pane(side)
        let selected = pane.snapshot.rows.filter { pane.selectedPaths.contains($0.path) }
        let items = selected.count > 1 ? selected : pane.snapshot.rows
        guard !items.isEmpty, canPerform(.batchRename, from: side) else {
            NSSound.beep()
            return
        }
        let isLocal = fileURLProvider.map { $0.id == pane.provider.id } ?? false
        let model = BatchRenameModel(
            provider: pane.provider,
            items: items,
            forbiddenCharacters: isLocal
                ? RenamePlanner.localForbiddenCharacters
                : RenamePlanner.remoteForbiddenCharacters
        )
        batchRename = model
        Task { await model.load() }
    }

    /// Runs the renames the sheet previews. Does nothing while the preview has problems.
    /// The whole batch is one operation (progress, cancel) and one undo step.
    func confirmBatchRename(_ model: BatchRenameModel) async {
        guard model.canRename, let request = model.preview.request(on: model.provider) else {
            NSSound.beep()
            return
        }
        batchRename = nil
        let result = await history.run(request)
        if let message = BatchRenameReport.message(
            state: result.state, journal: result.journal, planned: model.preview.entries.count
        ) {
            operations.failureMessage = message
        }
    }

    /// Closes the sheet without renaming anything.
    func dismissBatchRename() {
        batchRename = nil
    }
}

/// What the user is told when a batch rename stops or skips items: what was renamed, so nothing
/// is a surprise. A batch that failed before starting is reported by the operations center.
enum BatchRenameReport {
    /// How many renamed items are listed by name.
    static let listLimit = 10

    /// `nil` when every rename ran (or none could start: the center already shows that error).
    static func message(state: OperationState, journal: [JournalEntry], planned: Int) -> String? {
        switch state {
        case .completed(skipped: 0), .failed, .queued, .running, .paused:
            return nil
        case .completed, .cancelled:
            break
        }
        let renamed: [(from: VFSPath, to: VFSPath)] = journal.compactMap { entry in
            guard case let .moved(from, to) = entry else { return nil }
            return (from, to)
        }
        var lines = [String(localized: "Renamed \(renamed.count) of \(planned) items.", bundle: .module)]
        lines += renamed.prefix(listLimit).map { "\($0.from.name) → \($0.to.name)" }
        if renamed.count > listLimit {
            lines.append(String(localized: "…and \(renamed.count - listLimit) more.", bundle: .module))
        }
        return lines.joined(separator: "\n")
    }
}
