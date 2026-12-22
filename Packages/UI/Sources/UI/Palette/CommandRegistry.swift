/// Every command the palette offers, built from the command sources so nothing is listed by hand:
/// all ``PaneCommand`` cases, all ``WindowCommand`` cases, the Go menu's favorite places and the
/// commands of enabled plugins.
@MainActor
public enum CommandRegistry {
    /// The palette's commands for `window`, as they are right now, acting on the active pane.
    public static func descriptors(for window: DualPaneViewModel) -> [CommandDescriptor] {
        paneCommands(window) + windowCommands(window) + places(window) + pluginCommands(window)
            + pluginLocations(window)
    }

    /// The id a pane command is saved under in the recents list.
    public static func id(_ command: PaneCommand) -> String {
        KeymapCommand.pane(command).id
    }

    /// The id a window command is saved under in the recents list.
    public static func id(_ command: WindowCommand) -> String {
        KeymapCommand.window(command).id
    }

    private static func paneCommands(_ window: DualPaneViewModel) -> [CommandDescriptor] {
        PaneCommand.allCases.map { command in
            let info = command.info
            return CommandDescriptor(
                id: id(command),
                title: info.title,
                subtitle: info.category.title,
                symbol: info.symbol,
                shortcut: window.keymap.displayShortcut(for: .pane(command)),
                isEnabled: window.isAvailable(command)
            ) { [weak window] in
                guard let window else { return }
                window.perform(command, from: window.activeSide)
            }
        }
    }

    private static func windowCommands(_ window: DualPaneViewModel) -> [CommandDescriptor] {
        WindowCommand.allCases.map { command in
            let info = command.info
            return CommandDescriptor(
                id: id(command),
                title: title(of: command, in: window),
                subtitle: info.category.title,
                symbol: info.symbol,
                shortcut: window.keymap.displayShortcut(for: .window(command)),
                isEnabled: window.canPerform(command)
            ) { [weak window] in
                window?.perform(command)
            }
        }
    }

    /// "Undo Copy" rather than "Undo", like the Edit menu.
    private static func title(of command: WindowCommand, in window: DualPaneViewModel) -> String {
        switch command {
        case .undo:
            window.history.undoTitle.map { String(localized: "Undo \($0)", bundle: .module) } ?? command.info.title
        case .redo:
            window.history.redoTitle.map { String(localized: "Redo \($0)", bundle: .module) } ?? command.info.title
        default:
            command.info.title
        }
    }

    private static func pluginCommands(_ window: DualPaneViewModel) -> [CommandDescriptor] {
        (window.plugins?.commands ?? []).map { plugin in
            let command = KeymapCommand.plugin(plugin.id)
            return CommandDescriptor(
                id: command.id,
                title: plugin.title,
                subtitle: plugin.pluginName,
                symbol: command.info.symbol,
                shortcut: window.keymap.displayShortcut(for: command),
                isEnabled: window.isAvailable(command)
            ) { [weak window] in
                guard let window else { return }
                window.perform(command, from: window.activeSide)
            }
        }
    }

    /// "Open Example Files": the file systems of enabled provider plugins (ADR 0019).
    private static func pluginLocations(_ window: DualPaneViewModel) -> [CommandDescriptor] {
        (window.plugins?.locations ?? []).map { location in
            CommandDescriptor(
                id: "pluginLocation.\(location.id)",
                title: String(localized: "Open \(location.title)", bundle: .module),
                subtitle: location.pluginName,
                symbol: "puzzlepiece.extension",
                isEnabled: window.isShowingPanes
            ) { [weak window] in
                window?.openPluginLocation(location)
            }
        }
    }

    private static func places(_ window: DualPaneViewModel) -> [CommandDescriptor] {
        window.sidebar.favorites.map { item in
            CommandDescriptor(
                id: "go.\(item.path.string)",
                title: String(localized: "Go to \(item.title)", bundle: .module),
                subtitle: CommandCategory.navigation.title,
                symbol: item.systemImage
            ) { [weak window] in
                window?.open(item.path)
            }
        }
    }
}

public extension DualPaneViewModel {
    /// Whether `command` can run from the active pane now: the window state it needs (a cursor,
    /// a selection, no dialog), the file systems' capabilities, and archive support for the
    /// archive commands. The palette dims it otherwise; the menus disable it.
    func isAvailable(_ command: PaneCommand) -> Bool {
        let needsArchives = command == .openArchive || command == .createArchive
        return !isRenaming && isAvailable(command.info.requirement, side: activeSide)
            && canPerform(command, from: activeSide)
            && (!needsArchives || archives != nil)
    }

    /// The panes have the keyboard: no dialog, sheet or palette is up.
    internal var isShowingPanes: Bool {
        prompt == nil && batchRename == nil && compareSession == nil && serverSheet == nil && uninstaller == nil
            && !isSearchShown && palette == nil && operations.questions.isEmpty && !isRenaming
    }

    internal func isAvailable(_ requirement: CommandRequirement, side: Side) -> Bool {
        let pane = pane(side)
        switch requirement {
        case .none: return true
        case .idle: return isShowingPanes
        case .cursor: return isShowingPanes && pane.cursorItem != nil
        case .cursorFile: return isShowingPanes && pane.cursorItem.map { $0.kind != .directory } == true
        case .targets: return isShowingPanes && !pane.operationTargets.isEmpty
        case .rows: return isShowingPanes && !pane.snapshot.rows.isEmpty
        case .multipleTabs: return tabs(side).tabs.count > 1
        case .canGoBackOrExit, .canGoForward, .canGoUp, .inArchive: return isNavigationPossible(requirement, in: pane)
        }
    }

    /// The requirements about where the pane is and where it can go.
    private func isNavigationPossible(_ requirement: CommandRequirement, in pane: PaneViewModel) -> Bool {
        switch requirement {
        case .canGoBackOrExit: pane.canGoBackOrExit
        case .canGoForward: pane.history.canGoForward
        case .canGoUp: pane.canGoUp
        case .inArchive: pane.isInArchive
        default: false
        }
    }
}
