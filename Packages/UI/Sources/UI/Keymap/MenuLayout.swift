/// Where each command sits in the menu bar. Titles, enabled state and shortcuts come from the
/// command registry (``KeymapCommand/info`` and the same availability check as the palette)
/// and the active ``Keymap``; this table only says the place.
public enum MenuLayout {
    /// A menu entry.
    public enum Entry: Hashable, Sendable {
        /// A command's menu item.
        case command(KeymapCommand)
        /// A separator.
        case divider
    }

    /// File menu, after New Window: tabs.
    public static let tabs: [Entry] = [.pane(.newTab), .pane(.closeTab), .pane(.nextTab), .pane(.previousTab)]

    /// File menu, after the tabs: file commands.
    public static let file: [Entry] = [
        .divider, .pane(.newFolder), .pane(.newFile), .pane(.pinFolder), .pane(.pinCurrentFolder),
        .window(.connectToServer),
        .window(.mountInFinder),
        .window(.unmountFromFinder), .pane(.search), .window(.showSearchResults), .pane(.openInTerminal), .divider,
        .pane(.view), .pane(.edit), .pane(.editBuiltIn),
        .pane(.copyToOtherPane), .pane(.moveToOtherPane), .pane(.rename), .pane(.batchRename),
        .pane(.createArchive), .divider, .pane(.trash), .pane(.deletePermanently), .divider, .pane(.uninstallApp),
    ]

    /// File menu, in place of Print.
    public static let print: [Entry] = [.window(.quickOpen)]

    /// Edit menu, replacing Undo / Redo (titles say what is undone).
    public static let undoRedo: [Entry] = [.window(.undo), .window(.redo)]

    /// Edit menu, after Copy / Paste. ⌘C / ⌘V stay the system's Copy / Paste: the table answers
    /// them (`PaneNSTableView`), and text fields in dialogs keep working.
    public static let pasteboard: [Entry] = [.pane(.moveHere)]

    /// View menu.
    public static let view: [Entry] = [
        .pane(.viewAsList), .pane(.viewAsIcons), .pane(.viewAsGrid), .pane(.zoomIn), .pane(.zoomOut),
        .pane(.zoomReset), .divider,
        .pane(.toggleHidden), .pane(.reload), .pane(.calculateSizes), .pane(.quickLook), .divider,
    ]

    /// Go menu (the favorite places follow).
    public static let goMenu: [Entry] = [
        .pane(.back), .pane(.forward), .pane(.goUp), .pane(.exitArchive), .pane(.open), .pane(.openArchive), .divider,
    ]

    /// Commands menu (power tools).
    public static let commands: [Entry] = [.window(.compareFolders)]

    /// Right-click menu on a file or folder: every command that acts on the selection, after New Folder /
    /// New File (they create in the pane's folder: a full folder has no empty space to click on). Items the
    /// current location can't do (no Trash on a server, "Open Archive" on a text file) stay in place, greyed.
    public static let itemContextMenu: [Entry] = [
        .pane(.newFolder), .pane(.newFile), .divider,
        .pane(.open), .pane(.openArchive), .pane(.view), .pane(.edit), .pane(.editBuiltIn), .pane(.quickLook), .divider,
        .pane(.copyItems), .pane(.paste), .pane(.moveHere), .pane(.copyToOtherPane), .pane(.moveToOtherPane), .divider,
        .pane(.rename), .pane(.batchRename), .pane(.createArchive), .pane(.calculateSizes), .pane(.pinFolder), .divider,
        .pane(.trash), .pane(.deletePermanently), .divider,
        .pane(.openInTerminal), .pane(.uninstallApp),
    ]

    /// Right-click menu on the empty part of a pane: commands that act on the folder itself.
    public static let emptyContextMenu: [Entry] = [
        .pane(.newFolder), .pane(.newFile), .pane(.paste), .pane(.moveHere), .divider,
        .pane(.viewAsList), .pane(.viewAsIcons), .pane(.viewAsGrid), .divider,
        .pane(.pinCurrentFolder), .pane(.reload), .pane(.toggleHidden), .pane(.openInTerminal),
    ]

    /// Every section.
    public static let all: [[Entry]] = [tabs, file, print, undoRedo, pasteboard, view, goMenu, commands]

    /// Commands without a menu item: the pane handles their keys (Tab, arrows) or the standard
    /// Edit menu does (⌘C / ⌘V).
    public static let paneOnly: Set<KeymapCommand> = [
        .pane(.switchPane), .pane(.expand), .pane(.collapse), .pane(.copyItems), .pane(.paste),
    ]
}

extension MenuLayout.Entry {
    /// A pane command's item.
    static func pane(_ command: PaneCommand) -> Self {
        .command(.pane(command))
    }

    /// A window command's item.
    static func window(_ command: WindowCommand) -> Self {
        .command(.window(command))
    }
}
