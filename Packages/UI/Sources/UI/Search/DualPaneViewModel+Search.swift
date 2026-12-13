import AppKit
import Core
import Features

public extension DualPaneViewModel {
    /// Opens the search window for the active pane's folder (⌥F7 / ⌘F). The previous search's
    /// form and, if the folder is the same, its results are kept.
    func showSearch() {
        let pane = activePane
        // A results pane searches where its results came from, not its own (virtual) root.
        let provider = pane.operationProvider
        let root = pane.resultsProvider?.searchedFolder ?? pane.path
        if let searchModel {
            searchModel.retarget(provider: provider, root: root)
        } else {
            searchModel = SearchModel(service: searchService, provider: provider, root: root)
        }
        isSearchShown = true
    }

    /// Closes the search window. A running search keeps going; its results are there next time.
    func closeSearch() {
        isSearchShown = false
    }

    /// Shows a result in a pane that browses the searched file system (the active one first),
    /// selecting it in its folder (a results pane shows that folder instead of the results), and closes the search
    /// window.
    func reveal(_ hit: SearchHit) {
        guard let search = searchModel else { return }
        let sides = [activeSide, activeSide.other]
        guard let side = sides.first(where: { pane($0).operationProvider.id == search.provider.id }) else {
            // Both panes moved to other locations since the search started.
            NSSound.beep()
            return
        }
        isSearchShown = false
        activate(side)
        // Not named `pane`: older compilers read `let pane = pane(side)` as referring to itself.
        let target = pane(side)
        if let leave = target.onLeaveResults, target.isResultsList {
            // The results pane is flat: put the real folder in its place, with the hit selected.
            leave(target, hit.item.path.parent, hit.item.path)
        } else {
            target.reveal(hit.item)
        }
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
