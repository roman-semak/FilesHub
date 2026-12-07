import Core
import Features
import VFS

/// Panes that show search results ("Feed to pane"): a flat, read-only list whose rows are real
/// files on the searched file system (see ``SearchResultsProvider``).
public extension PaneViewModel {
    /// The results folder this pane shows, or `nil` for an ordinary pane.
    var resultsProvider: SearchResultsProvider? {
        provider as? SearchResultsProvider
    }

    /// `true` while the pane lists search results instead of a real folder.
    var isResultsList: Bool {
        resultsProvider != nil
    }

    /// The file system the pane's *rows* live on. For a results pane that is the searched file
    /// system, not the read-only folder, so copy, move, Trash, rename, view and Quick Look act on
    /// the real files. For every other pane it is just ``provider``.
    ///
    /// Anything that *creates* something in the pane's folder (new folder, paste, drop) must keep
    /// using ``provider``: the results folder refuses writes.
    var operationProvider: any FileSystemProvider {
        resultsProvider?.backing ?? provider
    }
}
