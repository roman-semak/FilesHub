import Core

// MARK: - Cursor

/// Selection and the cursor row.
public extension PaneViewModel {
    /// Called by the table when the user changes the selection.
    func userDidSelect(_ paths: Set<VFSPath>, cursor: VFSPath?) {
        guard paths != selectedPaths || cursor != self.cursor else { return }
        selectedPaths = paths
        self.cursor = cursor
    }

    /// Whether ``goBack()`` goes somewhere: through the history, or out of an archive or a results list.
    var canGoBackOrExit: Bool {
        history.canGoBack || onExitRoot != nil
    }

    /// Whether the pane browses an archive (not a search result), which ``exitArchive()`` can leave.
    var isInArchive: Bool {
        onExitRoot != nil && !isResultsList
    }

    /// Leaves the archive from any depth for the folder that holds it, with the cursor on the archive.
    func exitArchive() {
        guard isInArchive else { return }
        onExitRoot?(self)
    }

    /// Whether ``goUp()`` goes somewhere: a parent folder, or out of an archive.
    var canGoUp: Bool {
        !path.isRoot || onExitRoot != nil
    }

    /// The row under the cursor.
    var cursorItem: FileItem? {
        guard let cursor else { return nil }
        return snapshot.rows.first { $0.path == cursor }
    }
}
