/// In-place rename: the pane holds the session, the table shows the field, the window runs the
/// operation (see `DualPaneViewModel+Rename`).
public extension PaneViewModel {
    /// Starts editing the name of the row under the cursor.
    func beginRename() {
        guard renaming == nil, let item = cursorItem, item.path.parent != nil else { return }
        renaming = RenameSession(item: item)
    }

    /// Ends `session`. Returns `false` if the pane had already dropped it (the item vanished or the
    /// pane navigated): the typed name must then be thrown away.
    @discardableResult
    func endRename(_ session: RenameSession) -> Bool {
        guard renaming?.id == session.id else { return false }
        renaming = nil
        return true
    }
}

extension PaneViewModel {
    /// Called with every new set of rows: an item removed or renamed by someone else ends the editing.
    func endRenameIfItemIsGone() {
        guard let session = renaming, !snapshot.rows.contains(where: session.isAbout) else { return }
        renaming = nil
    }
}
