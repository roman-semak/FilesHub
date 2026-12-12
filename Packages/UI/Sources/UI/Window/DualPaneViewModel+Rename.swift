import Core
import Foundation
import VFS

/// Rename (⇧F6 / F2): edited in place in the name cell.
extension DualPaneViewModel {
    /// `true` while a name is being typed in one of the visible panes. File commands and menu
    /// shortcuts are off meanwhile.
    var isRenaming: Bool {
        left.renaming != nil || right.renaming != nil
    }

    /// Where a rename is a copy and a delete (S3), the dialog stays: it has to say so before the
    /// user commits, and a name cell has no room for that.
    func startRename(in pane: PaneViewModel) {
        guard let item = pane.cursorItem, let folder = item.path.parent else { return }
        guard pane.operationProvider.capabilities.contains(.moveIsCopy) else {
            pane.beginRename()
            return
        }
        prompt = .name(NameDraft(
            purpose: .rename(item), provider: pane.operationProvider, folder: folder, name: item.name
        ))
    }

    /// Renames with the name typed in the cell, through the same path as the name dialog. An invalid
    /// name opens that dialog with the typed text and the reason.
    /// - Returns: the running rename, or `nil` if there is nothing to do.
    @discardableResult
    func commitRename(_ session: RenameSession, to name: String, in pane: PaneViewModel) -> Task<Void, Never>? {
        // Fails when the pane already dropped the session (the item vanished): never rename then.
        guard pane.endRename(session) else { return nil }
        let item = session.item
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        // An untouched name (even one with stray spaces) and an emptied field mean "leave it".
        guard name != item.name, trimmed != item.name, !trimmed.isEmpty,
              let folder = item.path.parent, prompt == nil
        else { return nil }
        // A results pane renames the real file, so this works on the searched file system.
        let draft = NameDraft(
            purpose: .rename(item), provider: pane.operationProvider, folder: folder, name: item.name
        )
        return Task { await confirmName(draft, name: name, in: pane) }
    }
}
