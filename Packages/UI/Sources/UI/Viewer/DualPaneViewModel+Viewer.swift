import Core

extension DualPaneViewModel {
    /// Handles F3 and ⇧F4; returns `false` for other commands.
    func performViewerCommand(_ command: PaneCommand, from side: Side) -> Bool {
        switch command {
        case .view: openInViewer(from: pane(side), editing: false)
        case .editBuiltIn: openInViewer(from: pane(side), editing: true)
        default: return false
        }
        return true
    }

    /// F3 / ⇧F4: opens the file under the cursor in the built-in viewer or editor. It reads through
    /// the pane's provider, so files on servers work the same as local ones. In a search-results
    /// pane that is the searched file system (``PaneViewModel/operationProvider``).
    func openInViewer(from pane: PaneViewModel, editing: Bool) {
        guard let item = pane.cursorItem, item.kind != .directory else { return }
        viewers.open(item.path, on: pane.operationProvider, editing: editing)
    }
}
