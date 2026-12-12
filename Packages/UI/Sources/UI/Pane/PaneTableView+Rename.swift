import AppKit
import Core

extension PaneTableView {
    static func dismantleNSView(_: NSScrollView, coordinator: Coordinator) {
        coordinator.abandonRename()
    }
}

/// Editing a name in place.
///
/// The field is *not* part of the name cell: the table recycles cells on diffs, reloads and
/// scrolling, which would end the editing. It is laid over the cell as a sibling of the table
/// (inside the scroll view's clip view, so it scrolls with the rows), and is moved to wherever the
/// item's row is after every change.
extension PaneTableView.Coordinator {
    /// Starts, moves or ends the field to match the pane's session.
    func syncRename(_ session: RenameSession?, in tableView: PaneNSTableView) {
        if let field = renameField, field.session.id != session?.id {
            // The pane dropped the session: the item is gone, or the folder changed.
            removeRenameField(refocus: true)
        }
        guard let session else { return }
        if renameField == nil {
            beginRename(session, in: tableView)
        } else {
            layoutRenameField()
        }
    }

    /// The table is going away (e.g. a tab switch): forget the session without renaming.
    func abandonRename() {
        guard let field = renameField else { return }
        removeRenameField(refocus: false)
        let onRename = actions.onRename
        // This runs while SwiftUI tears views down; the model must not change until it is done.
        Task { @MainActor in onRename(field.session, nil) }
    }

    /// Keeps the field over its item's name.
    func layoutRenameField() {
        guard let tableView, let field = renameField, let container = field.superview,
              let row = rows.firstIndex(where: field.session.isAbout)
        else { return }
        let column = tableView.column(withIdentifier: PaneColumn.name.identifier)
        let cell = tableView.frameOfCell(atColumn: column, row: row)
        // 3 pt left of the label, so the text doesn't jump when the bezel appears.
        let x = cell.minX + PaneNameCell.textLeading(depth: depth(of: rows[row])) - 3
        let height = field.intrinsicContentSize.height
        let frame = NSRect(x: x, y: cell.midY - height / 2, width: max(cell.maxX - x - 2, 40), height: height)
        field.frame = container.convert(frame, from: tableView)
    }

    /// Tree indentation of a row.
    func depth(of item: FileItem) -> Int {
        isFlat ? 0 : item.path.components.count - root.components.count - 1
    }

    func tableViewColumnDidResize(_: Notification) {
        layoutRenameField()
    }

    func tableViewColumnDidMove(_: Notification) {
        layoutRenameField()
    }

    private func beginRename(_ session: RenameSession, in tableView: PaneNSTableView) {
        guard let window = tableView.window, let row = rows.firstIndex(where: session.isAbout) else {
            let onRename = actions.onRename
            Task { @MainActor in onRename(session, nil) }
            return
        }
        tableView.scrollRowToVisible(row)
        let field = RenameField(session: session, font: theme.font)
        field.onEnd = { [weak self] in self?.renameEnded($0, session: session) }
        renameField = field
        tableView.isRenaming = true
        (tableView.enclosingScrollView?.contentView ?? tableView).addSubview(field)
        layoutRenameField()
        // Rename can start while the Quick Look panel is key: typing must go to the field, not to it.
        window.makeKey()
        window.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = RenameSession.nameSelection(for: session.item)
    }

    private func renameEnded(_ outcome: RenameField.Outcome, session: RenameSession) {
        switch outcome {
        case let .commit(name, refocus):
            removeRenameField(refocus: refocus)
            actions.onRename(session, name)
        case .cancel:
            removeRenameField(refocus: true)
            actions.onRename(session, nil)
        }
    }

    /// - Parameter refocus: give the keyboard back to the table, if the field has it.
    private func removeRenameField(refocus: Bool) {
        guard let field = renameField else { return }
        let hadFocus = field.currentEditor() != nil
        field.abandon()
        renameField = nil
        tableView?.isRenaming = false
        guard refocus else {
            // Focus is moving elsewhere right now: removing the field mid-change would disturb that.
            Task { @MainActor in field.removeFromSuperview() }
            return
        }
        if hadFocus {
            tableView?.window?.makeFirstResponder(tableView)
        }
        field.removeFromSuperview()
    }
}
