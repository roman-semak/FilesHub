/// What the palette needs to show a command: its title, icon, group, shortcut, and when it can run.
public struct CommandInfo: Sendable {
    /// Title, the same text as the menu item.
    public let title: String
    /// SF Symbol name.
    public let symbol: String
    /// Group shown as the subtitle.
    public let category: CommandCategory
    /// The shortcut shown in the menu, if any.
    public let shortcut: CommandShortcut?
    /// What the window must look like for the command to make sense (beyond provider capabilities).
    let requirement: CommandRequirement

    init(
        _ title: String, symbol: String, category: CommandCategory,
        shortcut: CommandShortcut? = nil, requires requirement: CommandRequirement = .none
    ) {
        self.title = title
        self.symbol = symbol
        self.category = category
        self.shortcut = shortcut
        self.requirement = requirement
    }
}

/// Groups of commands, shown as the palette's subtitle.
public enum CommandCategory: Sendable {
    case navigation, tabs, view, file, window

    /// The group's name.
    public var title: String {
        switch self {
        case .navigation: String(localized: "Go", bundle: .module)
        case .tabs: String(localized: "Tabs", bundle: .module)
        case .view: String(localized: "View", bundle: .module)
        case .file: String(localized: "File", bundle: .module)
        case .window: String(localized: "Window", bundle: .module)
        }
    }
}

/// Window state a command needs. The menus check the same conditions (``DualPaneCommands``).
enum CommandRequirement: Sendable {
    /// Always possible.
    case none
    /// No dialog is up.
    case idle
    /// A row is under the cursor.
    case cursor
    /// A file (not a folder) is under the cursor, and no dialog is up.
    case cursorFile
    /// The cursor or a selection gives items to act on, and no dialog is up.
    case targets
    /// The folder has rows, and no dialog is up.
    case rows
    /// The active side has more than one tab.
    case multipleTabs
    /// History can go back.
    case canGoBack
    /// History can go forward.
    case canGoForward
    /// The pane isn't at the root.
    case notRoot
}

public extension PaneCommand {
    /// How the command appears in the ⌘K palette.
    ///
    /// The switch is exhaustive on purpose: a new ``PaneCommand`` case doesn't compile until it is
    /// described here, and then it shows up in the palette by itself.
    var info: CommandInfo {
        typealias Key = CommandShortcut
        switch self {
        case .open:
            return CommandInfo(
                String(localized: "Open", bundle: .module), symbol: "arrow.down.forward.square", category: .navigation,
                shortcut: Key("↓", .command, keyCode: 125), requires: .cursor
            )
        case .goUp:
            return CommandInfo(
                String(localized: "Enclosing Folder", bundle: .module), symbol: "arrow.up", category: .navigation,
                shortcut: Key("↑", .command, keyCode: 126), requires: .notRoot
            )
        case .back:
            return CommandInfo(
                String(localized: "Back", bundle: .module), symbol: "chevron.backward", category: .navigation,
                shortcut: Key("[", .command, keyCode: 33), requires: .canGoBack
            )
        case .forward:
            return CommandInfo(
                String(localized: "Forward", bundle: .module), symbol: "chevron.forward", category: .navigation,
                shortcut: Key("]", .command, keyCode: 30), requires: .canGoForward
            )
        case .switchPane:
            return CommandInfo(
                String(localized: "Switch to Other Pane", bundle: .module), symbol: "rectangle.split.2x1",
                category: .navigation, shortcut: Key("⇥", keyCode: 48)
            )
        case .toggleHidden:
            return CommandInfo(
                String(localized: "Show or Hide Hidden Files", bundle: .module), symbol: "eye", category: .view,
                shortcut: Key(".", [.shift, .command], keyCode: 47)
            )
        case .reload:
            return CommandInfo(
                String(localized: "Reload", bundle: .module), symbol: "arrow.clockwise", category: .view,
                shortcut: Key("R", .command, keyCode: 15)
            )
        case .quickLook:
            return CommandInfo(
                String(localized: "Quick Look", bundle: .module), symbol: "eye.square", category: .view,
                shortcut: Key("Y", .command, keyCode: 16), requires: .cursor
            )
        case .calculateSizes:
            return CommandInfo(
                String(localized: "Calculate Folder Sizes", bundle: .module), symbol: "sum", category: .view,
                shortcut: Key("S", [.option, .command], keyCode: 1)
            )
        case .expand:
            return CommandInfo(
                String(localized: "Expand Folder", bundle: .module), symbol: "chevron.down", category: .view,
                shortcut: Key("→", keyCode: 124), requires: .cursor
            )
        case .collapse:
            return CommandInfo(
                String(localized: "Collapse Folder", bundle: .module), symbol: "chevron.right", category: .view,
                shortcut: Key("←", keyCode: 123), requires: .cursor
            )
        case .newTab:
            return CommandInfo(
                String(localized: "New Tab", bundle: .module), symbol: "plus.rectangle.on.rectangle",
                category: .tabs, shortcut: Key("T", .command, keyCode: 17)
            )
        case .closeTab:
            return CommandInfo(
                String(localized: "Close Tab", bundle: .module), symbol: "xmark.rectangle", category: .tabs,
                shortcut: Key("W", .control, keyCode: 13), requires: .multipleTabs
            )
        case .nextTab:
            return CommandInfo(
                String(localized: "Show Next Tab", bundle: .module), symbol: "arrow.right.to.line", category: .tabs,
                shortcut: Key("]", [.shift, .command], keyCode: 30), requires: .multipleTabs
            )
        case .previousTab:
            return CommandInfo(
                String(localized: "Show Previous Tab", bundle: .module), symbol: "arrow.left.to.line",
                category: .tabs, shortcut: Key("[", [.shift, .command], keyCode: 33), requires: .multipleTabs
            )
        case .copyToOtherPane:
            return CommandInfo(
                String(localized: "Copy to Other Pane", bundle: .module), symbol: "doc.on.doc", category: .file,
                shortcut: Key("F5", keyCode: 96), requires: .targets
            )
        case .edit:
            return CommandInfo(
                String(localized: "Edit", bundle: .module), symbol: "pencil", category: .file,
                shortcut: Key("F4", keyCode: 118), requires: .cursorFile
            )
        case .view:
            return CommandInfo(
                String(localized: "View", bundle: .module), symbol: "doc.text.magnifyingglass", category: .file,
                shortcut: Key("F3", keyCode: 99), requires: .cursorFile
            )
        case .editBuiltIn:
            return CommandInfo(
                String(localized: "Edit in DualPane", bundle: .module), symbol: "square.and.pencil", category: .file,
                shortcut: Key("F4", .shift, keyCode: 118), requires: .cursorFile
            )
        case .openArchive:
            return CommandInfo(
                String(localized: "Open as Archive", bundle: .module), symbol: "archivebox", category: .navigation,
                shortcut: Key("⇟", .control, keyCode: 121), requires: .cursorFile
            )
        case .createArchive:
            return CommandInfo(
                String(localized: "Create Archive…", bundle: .module), symbol: "archivebox.fill", category: .file,
                shortcut: Key("F5", .option, keyCode: 96), requires: .targets
            )
        case .moveToOtherPane:
            return CommandInfo(
                String(localized: "Move to Other Pane", bundle: .module), symbol: "arrow.right.doc.on.clipboard",
                category: .file, shortcut: Key("F6", keyCode: 97), requires: .targets
            )
        case .rename:
            return CommandInfo(
                String(localized: "Rename…", bundle: .module), symbol: "character.cursor.ibeam", category: .file,
                shortcut: Key("F6", .shift, keyCode: 97), requires: .cursor
            )
        case .batchRename:
            return CommandInfo(
                String(localized: "Batch Rename…", bundle: .module), symbol: "list.bullet.rectangle",
                category: .file, shortcut: Key("M", .control, keyCode: 46), requires: .rows
            )
        case .newFolder:
            return CommandInfo(
                String(localized: "New Folder", bundle: .module), symbol: "folder.badge.plus", category: .file,
                shortcut: Key("N", [.shift, .command], keyCode: 45), requires: .idle
            )
        case .newFile:
            return CommandInfo(
                String(localized: "New File", bundle: .module), symbol: "doc.badge.plus", category: .file,
                shortcut: Key("N", [.option, .command], keyCode: 45), requires: .idle
            )
        case .trash:
            return CommandInfo(
                String(localized: "Move to Trash", bundle: .module), symbol: "trash", category: .file,
                shortcut: Key("⌫", .command, keyCode: 51), requires: .targets
            )
        case .deletePermanently:
            return CommandInfo(
                String(localized: "Delete Immediately…", bundle: .module), symbol: "trash.slash", category: .file,
                shortcut: Key("⌫", [.option, .command], keyCode: 51), requires: .targets
            )
        case .copyItems:
            return CommandInfo(
                String(localized: "Copy Items to Clipboard", bundle: .module), symbol: "doc.on.clipboard",
                category: .file, shortcut: Key("C", .command, keyCode: 8), requires: .targets
            )
        case .paste:
            return CommandInfo(
                String(localized: "Paste Items Here", bundle: .module), symbol: "clipboard", category: .file,
                shortcut: Key("V", .command, keyCode: 9), requires: .idle
            )
        case .moveHere:
            return CommandInfo(
                String(localized: "Move Item Here", bundle: .module), symbol: "arrow.down.doc", category: .file,
                shortcut: Key("V", [.option, .command], keyCode: 9), requires: .idle
            )
        case .search:
            return CommandInfo(
                String(localized: "Find Files…", bundle: .module), symbol: "magnifyingglass", category: .file,
                shortcut: Key("F", .command, keyCode: 3), requires: .idle
            )
        case .openInTerminal:
            return CommandInfo(
                String(localized: "Open in Terminal", bundle: .module), symbol: "terminal", category: .file,
                shortcut: Key("T", [.control, .option], keyCode: 17), requires: .idle
            )
        case .uninstallApp:
            return CommandInfo(
                String(localized: "Uninstall App…", bundle: .module), symbol: "trash.square", category: .file,
                requires: .idle
            )
        }
    }
}
