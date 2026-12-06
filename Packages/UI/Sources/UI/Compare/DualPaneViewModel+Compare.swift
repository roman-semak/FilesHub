import Features
import Operations

/// Compare Folders (M5 step A): compares the folders shown in the two panes.
public extension DualPaneViewModel {
    /// `true` when the Compare Folders command can run (no other dialog is up).
    var canCompareFolders: Bool {
        prompt == nil && compareSession == nil && serverSheet == nil && operations.questions.isEmpty
    }

    /// Opens the Compare Folders sheet for the two panes' current folders.
    func compareFolders() {
        guard canCompareFolders else { return }
        compareSession = CompareModel(
            left: Location(left.provider, left.path),
            right: Location(right.provider, right.path),
            leftTitle: Self.title(of: left),
            rightTitle: Self.title(of: right),
            submit: Self.queueSubmit(operations)
        )
    }

    /// Closes the sheet, stopping a compare or sync that is still running.
    func closeCompare() {
        compareSession?.cancel()
        compareSession = nil
    }

    private static func title(of pane: PaneViewModel) -> String {
        guard let name = pane.locationName else { return pane.path.string }
        return "\(name): \(pane.path.string)"
    }

    /// Runs sync batches on the window's operation queue, so they show up in the operations list
    /// with progress, pause and cancel, and their conflicts and errors use the usual sheets.
    private static func queueSubmit(_ center: OperationsCenter) -> SyncExecutor.Submit {
        { @MainActor batch in
            let id = await center.run(
                batch.request,
                title: OperationTitle.make(for: batch.request),
                policy: batch.policy
            )
            // Stopping the sync (Esc in the sheet) cancels the queued operation too.
            return await withTaskCancellationHandler {
                await center.result(of: id)
            } onCancel: {
                Task { @MainActor in center.cancel(id) }
            }
        }
    }
}
