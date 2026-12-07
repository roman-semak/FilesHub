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
        .divider, .pane(.newFolder), .pane(.newFile), .window(.connectToServer), .window(.mountInFinder),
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
        .pane(.toggleHidden), .pane(.reload), .pane(.calculateSizes), .pane(.quickLook), .divider,
    ]

    /// Go menu (the favorite places follow).
    public static let goMenu: [Entry] = [
        .pane(.back), .pane(.forward), .pane(.goUp), .pane(.open), .pane(.openArchive), .divider,
    ]

    /// Commands menu (power tools).
    public static let commands: [Entry] = [.window(.compareFolders)]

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
