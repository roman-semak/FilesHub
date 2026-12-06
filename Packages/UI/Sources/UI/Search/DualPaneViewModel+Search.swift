import AppKit
import Core
import Features

public extension DualPaneViewModel {
    /// Opens the search window for the active pane's folder (⌥F7 / ⌘F). The previous search's
    /// form and, if the folder is the same, its results are kept.
    func showSearch() {
        let pane = activePane
        if let searchModel {
            searchModel.retarget(provider: pane.provider, root: pane.path)
        } else {
            searchModel = SearchModel(service: searchService, provider: pane.provider, root: pane.path)
        }
        isSearchShown = true
    }

    /// Closes the search window. A running search keeps going; its results are there next time.
    func closeSearch() {
        isSearchShown = false
    }

    /// Shows a result in a pane that browses the searched file system (the active one first),
    /// selecting it in its folder, and closes the search window.
    func reveal(_ hit: SearchHit) {
        guard let search = searchModel else { return }
        let sides = [activeSide, activeSide.other]
        guard let side = sides.first(where: { pane($0).provider.id == search.provider.id }) else {
            // Both panes moved to other locations since the search started.
            NSSound.beep()
            return
        }
        isSearchShown = false
        activate(side)
        pane(side).reveal(hit.item)
    }
}

public extension PaneViewModel {
    /// Shows `item` in its folder with the cursor on it, showing hidden files if it is hidden.
    func reveal(_ item: FileItem) {
        guard let folder = item.path.parent else { return }
        if item.isHidden, !showsHidden {
            showsHidden = true
        }
        if folder == path {
            pendingReveal = item.path
            revealPendingItem()
            if pendingReveal != nil {
                // Not listed yet (e.g. created after the last listing): re-list, then select it.
                reload()
            }
        } else {
            navigate(to: folder, selecting: item.path)
        }
    }
}
