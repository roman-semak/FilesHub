/// Commands that aren't ``PaneCommand``s: they come from other menus (Compare Folders, servers,
/// undo) or open the palette's sibling, Quick Open.
///
/// Like ``PaneCommand/info``, ``info`` and ``DualPaneViewModel/perform(_:)`` switch exhaustively,
/// so a new case must say how it looks and what it does before it compiles.
public enum WindowCommand: String, CaseIterable, Sendable {
    /// Find a file below the active pane's folder (⌘P).
    case quickOpen
    /// Compare the two panes' folders (⌃⌘C).
    case compareFolders
    /// Show saved servers (⇧⌘K).
    case connectToServer
    /// Undo the last file operation (⌘Z).
    case undo
    /// Redo the last undone file operation (⇧⌘Z).
    case redo

    /// How the command appears in the palette.
    public var info: CommandInfo {
        switch self {
        case .quickOpen:
            CommandInfo(
                String(localized: "Quick Open…", bundle: .module), symbol: "doc.text.magnifyingglass",
                category: .navigation, shortcut: CommandShortcut("P", .command, keyCode: 35), requires: .idle
            )
        case .compareFolders:
            CommandInfo(
                String(localized: "Compare Folders…", bundle: .module), symbol: "rectangle.split.2x1.fill",
                category: .window, shortcut: CommandShortcut("C", [.control, .command], keyCode: 8)
            )
        case .connectToServer:
            CommandInfo(
                String(localized: "Connect to Server…", bundle: .module), symbol: "server.rack",
                category: .window, shortcut: CommandShortcut("K", [.shift, .command], keyCode: 40)
            )
        case .undo:
            CommandInfo(
                String(localized: "Undo", bundle: .module), symbol: "arrow.uturn.backward", category: .file,
                shortcut: CommandShortcut("Z", .command, keyCode: 6), requires: .idle
            )
        case .redo:
            CommandInfo(
                String(localized: "Redo", bundle: .module), symbol: "arrow.uturn.forward", category: .file,
                shortcut: CommandShortcut("Z", [.shift, .command], keyCode: 6), requires: .idle
            )
        }
    }
}

public extension DualPaneViewModel {
    /// Whether a window command can run now.
    func canPerform(_ command: WindowCommand) -> Bool {
        guard isAvailable(command.info.requirement, side: activeSide) else { return false }
        switch command {
        case .quickOpen: return true
        case .compareFolders: return canCompareFolders
        case .connectToServer: return servers != nil
        case .undo: return history.undoTitle != nil
        case .redo: return history.redoTitle != nil
        }
    }

    /// Runs a window command.
    func perform(_ command: WindowCommand) {
        switch command {
        case .quickOpen: showQuickOpen()
        case .compareFolders: compareFolders()
        case .connectToServer: showConnectToServer()
        case .undo: Task { await history.undo() }
        case .redo: Task { await history.redo() }
        }
    }
}
