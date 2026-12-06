import Core

extension DualPaneViewModel {
    /// F3 / ⇧F4: opens the file under the cursor in the built-in viewer or editor. It reads through
    /// the pane's provider, so files on servers work the same as local ones.
    func openInViewer(from pane: PaneViewModel, editing: Bool) {
        guard let item = pane.cursorItem, item.kind != .directory else { return }
        viewers.open(item.path, on: pane.provider, editing: editing)
    }
}
