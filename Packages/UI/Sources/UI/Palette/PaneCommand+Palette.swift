/// What the palette needs to show a command: its title, icon, group, and when it can run.
/// Shortcuts come from the active ``Keymap`` (see ``KeymapPreset``).
public struct CommandInfo: Sendable {
    /// Title, the same text as the menu item.
    public let title: String
    /// SF Symbol name.
    public let symbol: String
    /// Group shown as the subtitle.
    public let category: CommandCategory
    /// What the window must look like for the command to make sense (beyond provider capabilities).
    let requirement: CommandRequirement

    init(
        _ title: String, symbol: String, category: CommandCategory,
        requires requirement: CommandRequirement = .none
    ) {
        self.title = title
        self.symbol = symbol
        self.category = category
        self.requirement = requirement
    }
}

/// Groups of commands, shown as the palette's subtitle.
public enum CommandCategory: Sendable, CaseIterable {
    case navigation, tabs, view, file, window, plugins

    /// The group's name.
    public var title: String {
        switch self {
        case .navigation: String(localized: "Go", bundle: .module)
        case .tabs: String(localized: "Tabs", bundle: .module)
        case .view: String(localized: "View", bundle: .module)
        case .file: String(localized: "File", bundle: .module)
        case .window: String(localized: "Window", bundle: .module)
        case .plugins: String(localized: "Plugins", bundle: .module)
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
    /// History can go back, or the pane can leave an archive or a results list.
    case canGoBackOrExit
    /// History can go forward.
    case canGoForward
    /// The pane can go up: it isn't at the root, or it can leave an archive from the root.
    case canGoUp
    /// The pane browses an archive.
    case inArchive
}

public extension PaneCommand {
    /// How the command appears in the ⌘K palette.
    ///
    /// The switch is exhaustive on purpose: a new ``PaneCommand`` case doesn't compile until it is
    /// described here, and then it shows up in the palette by itself.
    var info: CommandInfo {
        switch self {
        case .open:
            CommandInfo(
                String(localized: "Open", bundle: .module), symbol: "arrow.down.forward.square", category: .navigation,
                requires: .cursor
            )
        case .goUp:
            CommandInfo(
                String(localized: "Enclosing Folder", bundle: .module), symbol: "arrow.up", category: .navigation,
                requires: .canGoUp
            )
        case .back:
            CommandInfo(
                String(localized: "Back", bundle: .module), symbol: "chevron.backward", category: .navigation,
                requires: .canGoBackOrExit
            )
        case .forward:
            CommandInfo(
                String(localized: "Forward", bundle: .module), symbol: "chevron.forward", category: .navigation,
                requires: .canGoForward
            )
        case .switchPane:
            CommandInfo(
                String(localized: "Switch to Other Pane", bundle: .module), symbol: "rectangle.split.2x1",
                category: .navigation
            )
        case .exitArchive:
            CommandInfo(
                String(localized: "Exit Archive", bundle: .module), symbol: "arrow.uturn.backward",
                category: .navigation, requires: .inArchive
            )
        case .pinFolder:
            CommandInfo(
                String(localized: "Add to Favorites", bundle: .module), symbol: "star", category: .navigation
            )
        case .pinCurrentFolder:
            CommandInfo(
                String(localized: "Add Current Folder to Favorites", bundle: .module), symbol: "star",
                category: .navigation
            )
        case .viewAsList:
            CommandInfo(
                String(localized: "View as List", bundle: .module), symbol: "list.bullet", category: .view
            )
        case .viewAsIcons:
            CommandInfo(
                String(localized: "View as Icons", bundle: .module), symbol: "square.grid.3x3", category: .view
            )
        case .viewAsGrid:
            CommandInfo(
                String(localized: "View as Grid", bundle: .module), symbol: "square.grid.2x2", category: .view
            )
        case .zoomIn:
            CommandInfo(
                String(localized: "Zoom In", bundle: .module), symbol: "plus.magnifyingglass", category: .view
            )
        case .zoomOut:
            CommandInfo(
                String(localized: "Zoom Out", bundle: .module), symbol: "minus.magnifyingglass", category: .view
            )
        case .zoomReset:
            CommandInfo(
                String(localized: "Actual Size", bundle: .module), symbol: "1.magnifyingglass", category: .view
            )
        case .toggleHidden:
            CommandInfo(
                String(localized: "Show or Hide Hidden Files", bundle: .module), symbol: "eye", category: .view
            )
        case .reload:
            CommandInfo(
                String(localized: "Reload", bundle: .module), symbol: "arrow.clockwise", category: .view
            )
        case .quickLook:
            CommandInfo(
                String(localized: "Quick Look", bundle: .module), symbol: "eye.square", category: .view,
                requires: .cursor
            )
        case .calculateSizes:
            CommandInfo(
                String(localized: "Calculate Folder Sizes", bundle: .module), symbol: "sum", category: .view
            )
        case .expand:
            CommandInfo(
                String(localized: "Expand Folder", bundle: .module), symbol: "chevron.down", category: .view,
                requires: .cursor
            )
        case .collapse:
            CommandInfo(
                String(localized: "Collapse Folder", bundle: .module), symbol: "chevron.right", category: .view,
                requires: .cursor
            )
        case .newTab:
            CommandInfo(
                String(localized: "New Tab", bundle: .module), symbol: "plus.rectangle.on.rectangle",
                category: .tabs
            )
        case .closeTab:
            CommandInfo(
                String(localized: "Close Tab", bundle: .module), symbol: "xmark.rectangle", category: .tabs,
                requires: .multipleTabs
            )
        case .nextTab:
            CommandInfo(
                String(localized: "Show Next Tab", bundle: .module), symbol: "arrow.right.to.line", category: .tabs,
                requires: .multipleTabs
            )
        case .previousTab:
            CommandInfo(
                String(localized: "Show Previous Tab", bundle: .module), symbol: "arrow.left.to.line",
                category: .tabs, requires: .multipleTabs
            )
        case .copyToOtherPane:
            CommandInfo(
                String(localized: "Copy to Other Pane", bundle: .module), symbol: "doc.on.doc", category: .file,
                requires: .targets
            )
        case .edit:
            CommandInfo(
                String(localized: "Edit", bundle: .module), symbol: "pencil", category: .file, requires: .cursorFile
            )
        case .view:
            CommandInfo(
                String(localized: "View", bundle: .module), symbol: "doc.text.magnifyingglass", category: .file,
                requires: .cursorFile
            )
        case .editBuiltIn:
            CommandInfo(
                String(localized: "Edit in DualPane", bundle: .module), symbol: "square.and.pencil", category: .file,
                requires: .cursorFile
            )
        case .openArchive:
            CommandInfo(
                String(localized: "Open as Archive", bundle: .module), symbol: "archivebox", category: .navigation,
                requires: .cursorFile
            )
        case .createArchive:
            CommandInfo(
                String(localized: "Create Archive…", bundle: .module), symbol: "archivebox.fill", category: .file,
                requires: .targets
            )
        case .moveToOtherPane:
            CommandInfo(
                String(localized: "Move to Other Pane", bundle: .module), symbol: "arrow.right.doc.on.clipboard",
                category: .file, requires: .targets
            )
        case .rename:
            CommandInfo(
                String(localized: "Rename…", bundle: .module), symbol: "character.cursor.ibeam", category: .file,
                requires: .cursor
            )
        case .batchRename:
            CommandInfo(
                String(localized: "Batch Rename…", bundle: .module), symbol: "list.bullet.rectangle",
                category: .file, requires: .rows
            )
        case .newFolder:
            CommandInfo(
                String(localized: "New Folder", bundle: .module), symbol: "folder.badge.plus", category: .file,
                requires: .idle
            )
        case .newFile:
            CommandInfo(
                String(localized: "New File", bundle: .module), symbol: "doc.badge.plus", category: .file,
                requires: .idle
            )
        case .trash:
            CommandInfo(
                String(localized: "Move to Trash", bundle: .module), symbol: "trash", category: .file,
                requires: .targets
            )
        case .deletePermanently:
            CommandInfo(
                String(localized: "Delete Immediately…", bundle: .module), symbol: "trash.slash", category: .file,
                requires: .targets
            )
        case .copyItems:
            CommandInfo(
                String(localized: "Copy Items to Clipboard", bundle: .module), symbol: "doc.on.clipboard",
                category: .file, requires: .targets
            )
        case .paste:
            CommandInfo(
                String(localized: "Paste Items Here", bundle: .module), symbol: "clipboard", category: .file,
                requires: .idle
            )
        case .moveHere:
            CommandInfo(
                String(localized: "Move Item Here", bundle: .module), symbol: "arrow.down.doc", category: .file,
                requires: .idle
            )
        case .search:
            CommandInfo(
                String(localized: "Find Files…", bundle: .module), symbol: "magnifyingglass", category: .file,
                requires: .idle
            )
        case .openInTerminal:
            CommandInfo(
                String(localized: "Open in Terminal", bundle: .module), symbol: "terminal", category: .file,
                requires: .idle
            )
        case .uninstallApp:
            CommandInfo(
                String(localized: "Uninstall App…", bundle: .module), symbol: "trash.square", category: .file,
                requires: .idle
            )
        }
    }
}
