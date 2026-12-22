/// Everything a pane can do from the keyboard. Menus, the keymap (``KeymapPreset``) and the ⌘K
/// palette all dispatch these, so each action is defined once.
public enum PaneCommand: String, CaseIterable, Sendable {
    /// Open the folder (or file) under the cursor.
    case open
    /// Go to the parent folder.
    case goUp
    /// History back.
    case back
    /// History forward.
    case forward
    /// Make the other pane active.
    case switchPane
    /// Show or hide hidden files.
    case toggleHidden
    /// Re-list the current folder.
    case reload
    /// Show or hide Quick Look for the selected files.
    case quickLook
    /// Compute the size of the selected folders (all folders if none are selected).
    case calculateSizes
    /// Expand the folder under the cursor in place (tree mode).
    case expand
    /// Collapse the folder under the cursor, or move to its parent if it's not expanded.
    case collapse
    /// Open a new tab on the current folder.
    case newTab
    /// Close the current tab (never the last one).
    case closeTab
    /// Select the next tab, wrapping around.
    case nextTab
    /// Select the previous tab, wrapping around.
    case previousTab
    /// Copy the selection to the other pane's folder (F5).
    case copyToOtherPane
    /// Edit the file under the cursor (F4): local files open in their default app; files on a
    /// server are downloaded, opened, and every save is uploaded back.
    case edit
    /// Move the selection to the other pane's folder (F6).
    case moveToOtherPane
    /// Rename the item under the cursor (⇧F6, F2).
    case rename
    /// Rename the selection (or every item in the folder) with patterns and a preview
    /// (⌃M, Total Commander's Multi-Rename).
    case batchRename
    /// Create a folder here (F7).
    case newFolder
    /// Create an empty file here.
    case newFile
    /// Move the selection to the Trash (F8, ⌘⌫).
    case trash
    /// Delete the selection permanently, after confirmation (⇧F8, ⌥⌘⌫).
    case deletePermanently
    /// Put the selection on the clipboard (⌘C).
    case copyItems
    /// Copy the clipboard's items here (⌘V).
    case paste
    /// Move the clipboard's items here (⌥⌘V).
    case moveHere
    /// Find files by name and content below the pane's folder (⌥F7, ⌘F).
    case search
    /// Uninstall the `.app` under the cursor (or one picked in `/Applications`): the app and its
    /// leftovers in `~/Library` go to the Trash after review.
    case uninstallApp
    /// Open the pane's local folder in the user's terminal app (⌃⌥T).
    case openInTerminal
    /// Show the file under the cursor in the built-in viewer: text, hex or image (F3).
    case view
    /// Edit the file under the cursor in the built-in text editor (⇧F4). F4 keeps opening the
    /// default app, so both are a key away.
    case editBuiltIn
    /// Browse the file under the cursor as an archive, whatever its extension (⌃PageDown,
    /// Total Commander). Return does the same for files that look like archives.
    case openArchive
    /// Pack the selection into a new zip or tar.gz (⌥F5, Total Commander).
    case createArchive
    /// Leave the archive being browsed for the folder that holds it (from any depth).
    case exitArchive
    /// Add the selected folders to the sidebar's Favorites, or remove them if they are there already (⌃⌘T).
    case pinFolder
    /// Add the folder the pane shows to Favorites, or remove it if it is there already.
    case pinCurrentFolder
    /// Show the folder as a list with columns (⌘1).
    case viewAsList
    /// Show the folder as icons with names under them (⌘2).
    case viewAsIcons
    /// Show the folder as large previews (⌘3).
    case viewAsGrid
    /// Make rows, icons or previews bigger (⌘+).
    case zoomIn
    /// Make rows, icons or previews smaller (⌘−).
    case zoomOut
    /// Back to the default size (⌘0).
    case zoomReset

    /// The commands that change how the folder is drawn; the pane handles them itself.
    public var isViewCommand: Bool {
        switch self {
        case .viewAsList, .viewAsIcons, .viewAsGrid, .zoomIn, .zoomOut, .zoomReset: true
        default: false
        }
    }

    /// Commands the window handles, because they act on more than one pane or tab, or open a dialog.
    public var isWindowCommand: Bool {
        switch self {
        case .switchPane, .newTab, .closeTab, .nextTab, .previousTab,
             .copyToOtherPane, .moveToOtherPane, .edit, .rename, .batchRename, .newFolder, .newFile, .trash,
             .deletePermanently, .copyItems, .paste, .moveHere, .search, .uninstallApp,
             .openInTerminal, .view, .editBuiltIn,
             .openArchive, .createArchive, .pinFolder, .pinCurrentFolder: true
        default: false
        }
    }
}
