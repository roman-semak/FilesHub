import AppKit
import Core
import Features
import VFS

/// "Show Results in Pane": the search results become a read-only virtual folder in a pane
/// (ADR 0018). The tab keeps its place; Backspace, ⌘[ or opening a folder leaves the results.
public extension DualPaneViewModel {
    /// Whether there are finished search results to show in a pane. It also holds while the search
    /// window is open, so the button, the menu and the palette agree.
    var canShowSearchResults: Bool {
        guard let search = searchModel, search.phase != .searching, !search.hits.isEmpty else { return false }
        return isShowingPanes || isSearchShown
    }

    /// Puts the search results in a pane that browses the searched file system (the active one
    /// first), in place of its current folder, and closes the search window. The pane's path bar
    /// reads "Search: <query>"; going up or back returns to the folder it showed before.
    func showSearchResultsInPane() {
        guard canShowSearchResults, let search = searchModel,
              let side = [activeSide, activeSide.other].first(where: {
                  pane($0).operationProvider.id == search.provider.id
              })
        else {
            // Nothing to show, or both panes moved to other file systems since the search started.
            NSSound.beep()
            return
        }
        let outer = pane(side)
        let results = SearchResultsProvider(
            backing: search.provider, searchedFolder: search.root, items: search.hits.map(\.item)
        )
        isSearchShown = false
        activate(side)
        tabs(side).replaceSelected(with: makeResultsPane(results, title: Self.title(of: search.query), outer: outer))
    }
}

extension DualPaneViewModel {
    /// The path bar's text: "Search: needle", or "Search results" when the query had no pattern.
    static func title(of query: SearchQuery?) -> String {
        guard let summary = query?.summary, !summary.isEmpty else {
            return String(localized: "Search results", bundle: .module)
        }
        return String(localized: "Search: \(summary)", bundle: .module)
    }

    /// A pane listing `results`. `outer` is the pane it replaces: it stays alive (stopped) in the
    /// closures below, and a fresh copy of it comes back when the user leaves the results.
    func makeResultsPane(_ results: SearchResultsProvider, title: String, outer: PaneViewModel) -> PaneViewModel {
        // Hidden results are there because the search asked for them, so don't filter them out.
        let pane = PaneViewModel(provider: results, path: .root, sortOrder: outer.sortOrder, showsHidden: true)
        pane.adoptView(of: outer)
        pane.locationName = title
        // Rows are real files, so opening and Quick Look work like in the pane they came from.
        pane.onOpenFile = outer.onOpenFile
        pane.previewURL = outer.previewURL
        // `weak self`: the window owns its panes; the panes must not keep the window alive.
        pane.onLeaveResults = { [weak self] results, folder, item in
            self?.leaveResults(results, to: outer, at: folder, selecting: item)
        }
        pane.onExitRoot = { results in
            results.onLeaveResults?(results, nil, results.cursor)
        }
        wireArchives(pane)
        return pane
    }

    /// Puts a real folder back in place of the results tab: `folder` on the searched file system,
    /// or `outer`'s own folder when `folder` is `nil`.
    func leaveResults(
        _ results: PaneViewModel,
        to outer: PaneViewModel,
        at folder: VFSPath?,
        selecting item: VFSPath?
    ) {
        // A fresh pane: a stopped one can't be started again.
        let back = outer.makeSibling(at: folder ?? outer.path)
        if let item, item.name.hasPrefix(".") {
            back.showsHidden = true // else the chosen item would be filtered out
        }
        for side in [Side.left, .right] where tabs(side).contains(results) {
            tabs(side).replace(results, with: back, selecting: item.flatMap { $0.parent == back.path ? $0 : nil })
        }
    }
}
