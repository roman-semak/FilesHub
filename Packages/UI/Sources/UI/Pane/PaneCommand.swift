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

    /// Commands the window handles, because they act on more than one pane or tab.
    public var isWindowCommand: Bool {
        switch self {
        case .switchPane, .newTab, .closeTab, .nextTab, .previousTab: true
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
    ]

    /// The command bound to a key press, if any.
    public static func command(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> PaneCommand? {
        let pressed = modifiers.intersection(relevantModifiers)
        return bindings.first { $0.keyCode == keyCode && $0.modifiers == pressed }?.command
    }
}
