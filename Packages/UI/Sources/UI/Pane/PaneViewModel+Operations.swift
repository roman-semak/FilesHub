import Core

public extension PaneViewModel {
    /// The folder New Folder and New File create in when a folder is what the user selected (or has the cursor
    /// on): the new item goes inside it. `nil` for a file, several rows or nothing, which means the shown folder.
    var newItemFolder: FileItem? {
        let targets = operationTargets
        guard targets.count == 1, let item = targets.first, item.kind == .directory else { return nil }
        return item
    }

    /// What a file operation acts on: the selected rows in table order, or the cursor row.
    var operationTargets: [FileItem] {
        let selected = snapshot.rows.filter { selectedPaths.contains($0.path) }
        if !selected.isEmpty {
            return selected
        }
        return cursorItem.map { [$0] } ?? []
    }

    /// Puts the cursor on `path` now if it is listed, otherwise as soon as it appears.
    func reveal(_ path: VFSPath) {
        pendingReveal = path
        revealPendingItem()
    }
}

extension PaneViewModel {
    func revealPendingItem() {
        guard let target = pendingReveal, snapshot.rows.contains(where: { $0.path == target }) else { return }
        pendingReveal = nil
        selectedPaths = [target]
        cursor = target
        selectionRequest += 1
    }
}
