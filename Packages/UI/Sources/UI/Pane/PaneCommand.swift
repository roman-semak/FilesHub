import AppKit

/// Everything a pane can do from the keyboard. Menus, the key map and (in M6) the ⌘K palette all
/// dispatch these, so each action is defined once.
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

    /// Commands the window handles, because they act on more than one pane or tab, or open a dialog.
    public var isWindowCommand: Bool {
        switch self {
        case .switchPane, .newTab, .closeTab, .nextTab, .previousTab,
             .copyToOtherPane, .moveToOtherPane, .edit, .rename, .batchRename, .newFolder, .newFile, .trash,
             .deletePermanently, .copyItems, .paste, .moveHere, .search, .uninstallApp,
             .openInTerminal, .view, .editBuiltIn,
             .openArchive, .createArchive: true
        default: false
        }
    }
}

/// Default key bindings (Total Commander + Finder conventions). It's a table, so the M7 keymap editor can replace it.
///
/// Bindings use hardware key codes, not characters. With a Ukrainian layout the `[` key produces
/// "х", so character-based matching would break ⌘[ for half our users.
public enum PaneKeymap {
    struct Binding {
        let keyCode: UInt16
        let modifiers: NSEvent.ModifierFlags
        let command: PaneCommand
    }

    private static let relevantModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    static let bindings: [Binding] = [
        Binding(keyCode: 36, modifiers: [], command: .open), // Return
        Binding(keyCode: 76, modifiers: [], command: .open), // keypad Enter
        Binding(keyCode: 125, modifiers: [.command], command: .open), // ⌘↓ (Finder)
        Binding(keyCode: 51, modifiers: [], command: .goUp), // Backspace (Total Commander)
        Binding(keyCode: 126, modifiers: [.command], command: .goUp), // ⌘↑ (Finder)
        Binding(keyCode: 33, modifiers: [.command], command: .back), // ⌘[
        Binding(keyCode: 30, modifiers: [.command], command: .forward), // ⌘]
        Binding(keyCode: 48, modifiers: [], command: .switchPane), // Tab
        Binding(keyCode: 48, modifiers: [.shift], command: .switchPane), // ⇧Tab
        Binding(keyCode: 47, modifiers: [.command, .shift], command: .toggleHidden), // ⌘⇧.
        Binding(keyCode: 15, modifiers: [.command], command: .reload), // ⌘R
        Binding(keyCode: 49, modifiers: [], command: .quickLook), // Space (Finder)
        Binding(keyCode: 16, modifiers: [.command], command: .quickLook), // ⌘Y (Finder)
        Binding(keyCode: 49, modifiers: [.option], command: .calculateSizes), // ⌥Space
        Binding(keyCode: 1, modifiers: [.command, .option], command: .calculateSizes), // ⌥⌘S
        Binding(keyCode: 124, modifiers: [], command: .expand), // → (Finder list view)
        Binding(keyCode: 123, modifiers: [], command: .collapse), // ←
        Binding(keyCode: 17, modifiers: [.command], command: .newTab), // ⌘T
        Binding(keyCode: 13, modifiers: [.control], command: .closeTab), // ⌃W (Total Commander)
        Binding(keyCode: 48, modifiers: [.control], command: .nextTab), // ⌃Tab
        Binding(keyCode: 48, modifiers: [.control, .shift], command: .previousTab), // ⌃⇧Tab
        Binding(keyCode: 30, modifiers: [.command, .shift], command: .nextTab), // ⇧⌘] (Finder)
        Binding(keyCode: 33, modifiers: [.command, .shift], command: .previousTab), // ⇧⌘[ (Finder)
        // File operations: Total Commander F-keys, plus Finder's shortcuts.
        Binding(keyCode: 99, modifiers: [], command: .view), // F3
        Binding(keyCode: 118, modifiers: [], command: .edit), // F4
        Binding(keyCode: 118, modifiers: [.shift], command: .editBuiltIn), // ⇧F4
        Binding(keyCode: 96, modifiers: [], command: .copyToOtherPane), // F5
        Binding(keyCode: 97, modifiers: [], command: .moveToOtherPane), // F6
        Binding(keyCode: 97, modifiers: [.shift], command: .rename), // ⇧F6
        Binding(keyCode: 120, modifiers: [], command: .rename), // F2
        Binding(keyCode: 46, modifiers: [.control], command: .batchRename), // ⌃M (Total Commander)
        Binding(keyCode: 98, modifiers: [], command: .newFolder), // F7
        Binding(keyCode: 45, modifiers: [.command, .shift], command: .newFolder), // ⇧⌘N (Finder)
        Binding(keyCode: 45, modifiers: [.command, .option], command: .newFile), // ⌥⌘N
        Binding(keyCode: 100, modifiers: [], command: .trash), // F8
        Binding(keyCode: 51, modifiers: [.command], command: .trash), // ⌘⌫ (Finder)
        Binding(keyCode: 100, modifiers: [.shift], command: .deletePermanently), // ⇧F8
        Binding(keyCode: 51, modifiers: [.command, .option], command: .deletePermanently), // ⌥⌘⌫ (Finder)
        Binding(keyCode: 8, modifiers: [.command], command: .copyItems), // ⌘C
        Binding(keyCode: 9, modifiers: [.command], command: .paste), // ⌘V
        Binding(keyCode: 9, modifiers: [.command, .option], command: .moveHere), // ⌥⌘V (Finder)
        Binding(keyCode: 98, modifiers: [.option], command: .search), // ⌥F7 (Total Commander)
        Binding(keyCode: 17, modifiers: [.control, .option], command: .openInTerminal), // ⌃⌥T
        Binding(keyCode: 121, modifiers: [.control], command: .openArchive), // ⌃PageDown (Total Commander)
        Binding(keyCode: 96, modifiers: [.option], command: .createArchive), // ⌥F5 (Total Commander)
    ]

    /// The command bound to a key press, if any.
    public static func command(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> PaneCommand? {
        let pressed = modifiers.intersection(relevantModifiers)
        return bindings.first { $0.keyCode == keyCode && $0.modifiers == pressed }?.command
    }
}
