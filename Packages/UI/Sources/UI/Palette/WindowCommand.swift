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
    /// Mount the active pane's server folder as a disk in Finder (ADR 0017).
    case mountInFinder
    /// Unmount the Finder disk that shows the active pane's folder.
    case unmountFromFinder
    /// Show the search results in the active pane as a read-only folder (⇧⌘↩).
    case showSearchResults

    /// How the command appears in the palette.
    public var info: CommandInfo {
        switch self {
        case .quickOpen:
            CommandInfo(
                String(localized: "Quick Open…", bundle: .module), symbol: "doc.text.magnifyingglass",
                category: .navigation, requires: .idle
            )
        case .compareFolders:
            CommandInfo(
                String(localized: "Compare Folders…", bundle: .module), symbol: "rectangle.split.2x1.fill",
                category: .window
            )
        case .connectToServer:
            CommandInfo(
                String(localized: "Connect to Server…", bundle: .module), symbol: "server.rack",
                category: .window
            )
        case .undo:
            CommandInfo(
                String(localized: "Undo", bundle: .module), symbol: "arrow.uturn.backward", category: .file,
                requires: .idle
            )
        case .redo:
            CommandInfo(
                String(localized: "Redo", bundle: .module), symbol: "arrow.uturn.forward", category: .file,
                requires: .idle
            )
        case .mountInFinder:
            CommandInfo(
                String(localized: "Mount in Finder", bundle: .module), symbol: "externaldrive.badge.plus",
                category: .window, requires: .idle
            )
        case .unmountFromFinder:
            CommandInfo(
                String(localized: "Unmount from Finder", bundle: .module), symbol: "eject", category: .window,
                requires: .idle
            )
        case .showSearchResults:
            // No `requires`: it must work while the search window (a sheet) is open; see `canShowSearchResults`.
            CommandInfo(
                String(localized: "Show Search Results in Pane", bundle: .module), symbol: "list.bullet.rectangle",
                category: .file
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
        case .mountInFinder: return canMountActivePane
        case .unmountFromFinder: return activeMount != nil
        case .showSearchResults: return canShowSearchResults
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
        case .mountInFinder: mountActivePane()
        case .unmountFromFinder: unmountActivePane()
        case .showSearchResults: showSearchResultsInPane()
        }
    }
}
