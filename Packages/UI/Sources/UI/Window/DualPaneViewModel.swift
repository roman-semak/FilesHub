import AppKit
import Core
import Features
import Observation
import Operations
import Plugins
import VFS

/// The two panes of a window and which one has keyboard focus.
@MainActor
@Observable
public final class DualPaneViewModel {
    /// A pane position.
    public enum Side: Sendable {
        case left
        case right

        /// The opposite side.
        public var other: Side {
            self == .left ? .right : .left
        }
    }

    /// Tabs of the left side.
    public let leftTabs: PaneTabs
    /// Tabs of the right side.
    public let rightTabs: PaneTabs
    /// The pane that receives keyboard commands.
    public private(set) var activeSide: Side = .left

    /// Places shown in the sidebar.
    public let sidebar: SidebarModel
    /// File operations started from this window.
    public let operations: OperationsCenter
    /// Undo and redo of this window's file operations.
    public let history: OperationHistory
    /// The dialog a file command is waiting on (F5 destination, a name, a delete confirmation).
    public internal(set) var prompt: OperationPrompt?
    /// The Batch Rename sheet (⌃M), when shown.
    public internal(set) var batchRename: BatchRenameModel?
    /// The provider that owns file URLs pasted or dropped from other apps (the local disk).
    /// The app sets it: only the app knows which provider is the local disk.
    @ObservationIgnored public var fileURLProvider: (any FileSystemProvider)?
    /// Where ⌘C / ⌘V go. Tests use a private pasteboard.
    @ObservationIgnored public var pasteboard: NSPasteboard = .general
    /// Saved servers (shared by all windows). The app sets it.
    @ObservationIgnored public var servers: ServersModel?
    /// Why the last "connect to server" failed, shown as an alert.
    public var connectionError: ConnectionFailure?
    /// The Compare Folders sheet, when shown (see `DualPaneViewModel+Compare`).
    public internal(set) var compareSession: CompareModel?
    /// The Connect to Server sheet or the server editor, when shown.
    public var serverSheet: ServerSheet?
    /// Asks for passwords and server trust while connecting (shared by all windows). The app sets it.
    @ObservationIgnored public var authPrompts: AuthPromptCenter?
    /// Remote files being edited locally (shared by all windows); `nil` without server support.
    @ObservationIgnored public var remoteEdits: RemoteEditsModel?
    /// "Open file" and Quick Look for local panes, kept to build local panes again later
    /// (e.g. when the sidebar sends a remote tab back to a local folder).
    /// Search by name and content. The app injects one with Spotlight for the local disk.
    @ObservationIgnored public var searchService = SearchService()
    /// The search window's state, kept between openings; `nil` until search is first opened.
    @ObservationIgnored public internal(set) var searchModel: SearchModel?
    /// Whether the search window is shown.
    public internal(set) var isSearchShown = false
    /// The ⌘K command palette or Quick Open, when shown (see `DualPaneViewModel+Palette`).
    public internal(set) var palette: PaletteOverlay?
    /// Recently run palette commands. The app may replace it (tests use their own defaults suite).
    @ObservationIgnored public var commandRecents = CommandRecents()
    /// What to run once the palette's sheet is gone.
    @ObservationIgnored var afterPaletteDismissal: (@MainActor () -> Void)?
    /// The Uninstall App review sheet, when shown.
    public internal(set) var uninstaller: UninstallerModel?
    /// An uninstaller alert (refused app, failure, partial result), when shown.
    public var uninstallNotice: UninstallNotice?
    /// Home folder, running apps and the app picker for the uninstaller. Tests inject a fake home.
    @ObservationIgnored public var uninstallerEnvironment: UninstallerEnvironment = .live
    /// Opens folders in the user's terminal app ("Open in Terminal"). Tests replace it.
    @ObservationIgnored public var terminal = TerminalLauncher.live()
    /// Viewer (F3) and built-in editor (⇧F4) windows opened from this window.
    @ObservationIgnored public let viewers = ViewerCenter()
    /// The active keymap: the pane keys, the palette and the menus all read it. The window view
    /// copies it from the app's ``KeymapStore``.
    public var keymap: Keymap = .standard
    /// Opens archives as folders and creates new ones; `nil` hides both. The app sets it.
    @ObservationIgnored public var archives: (any ArchiveService)?
    /// Why the last "open as archive" failed, shown as an alert.
    public internal(set) var archiveError: ConnectionFailure?
    /// Installed plugins (shared by all windows); `nil` hides plugin commands. The app sets it.
    @ObservationIgnored public var plugins: PluginManager?
    /// A plugin's message or failure, shown as an alert.
    public var pluginNotice: PluginNotice?
    /// Folders mounted in Finder (shared by all windows); `nil` hides the mount commands. The app sets it.
    @ObservationIgnored public var mounts: MountsModel?
    /// Why the last mount or unmount failed, shown as an alert.
    public var mountFailure: ConnectionFailure?
    /// Opens a mount point in Finder. Tests replace it.
    @ObservationIgnored public var mountOpener: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    @ObservationIgnored let localOpenFile: (@MainActor (FileItem) -> Void)?
    @ObservationIgnored let localPreviewURL: (@MainActor (FileItem) -> URL?)?
    @ObservationIgnored let localGitStatus: (any GitStatusProviding)?

    /// Creates a window model with one tab per side.
    public init(
        left: PaneViewModel,
        right: PaneViewModel,
        sidebar: SidebarModel = SidebarModel(),
        operations: OperationsCenter = OperationsCenter()
    ) {
        leftTabs = PaneTabs(left)
        rightTabs = PaneTabs(right)
        self.sidebar = sidebar
        self.operations = operations
        history = OperationHistory(center: operations)
        localOpenFile = left.onOpenFile
        localPreviewURL = left.previewURL
        localGitStatus = left.gitStatusSource
        for pane in [left, right] {
            // `weak`: the sidebar is owned by this model; panes must not keep it alive.
            pane.onDidNavigate = { [weak sidebar] in sidebar?.noteVisit($0) }
        }
        wireArchives(left)
        wireArchives(right)
        operations.onFinished = { [weak self] _ in self?.refreshUnwatchedPanes() }
    }

    /// Panes on providers that can't watch for changes don't see what an operation did: re-list them.
    private func refreshUnwatchedPanes() {
        for pane in [left, right] where !pane.provider.capabilities.contains(.watch) {
            pane.reload()
        }
    }

    /// Opens local `folder` in the active pane (sidebar click or Go menu). A tab showing a server
    /// goes back to the local disk.
    public func open(_ folder: VFSPath) {
        if let local = fileURLProvider, activePane.provider.id != local.id {
            tabs(activeSide).replaceSelected(with: makeLocalPane(local, at: folder))
        } else {
            activePane.navigate(to: folder)
        }
    }

    /// The visible left pane.
    public var left: PaneViewModel {
        leftTabs.selected
    }

    /// The visible right pane.
    public var right: PaneViewModel {
        rightTabs.selected
    }

    /// The tabs at `side`.
    public func tabs(_ side: Side) -> PaneTabs {
        side == .left ? leftTabs : rightTabs
    }

    /// The visible pane at `side`.
    public func pane(_ side: Side) -> PaneViewModel {
        tabs(side).selected
    }

    /// The pane with keyboard focus.
    public var activePane: PaneViewModel {
        pane(activeSide)
    }

    /// Makes `side` active. Setting the same value is a no-op, so focus callbacks during view
    /// updates don't trigger another SwiftUI update.
    public func activate(_ side: Side) {
        if activeSide != side {
            activeSide = side
        }
    }

    /// Runs a command from the pane at `side`.
    public func perform(_ command: PaneCommand, from side: Side) {
        switch command {
        case .switchPane: activate(side.other)
        case .newTab: tabs(side).newTab()
        case .closeTab: tabs(side).closeSelected()
        case .nextTab: tabs(side).selectRelative(1)
        case .previousTab: tabs(side).selectRelative(-1)
        case .edit: edit(from: pane(side))
        case .search, .batchRename, .openInTerminal: performTool(command, from: side)
        default:
            if !performToolCommand(command, from: side), !performFileCommand(command, from: side),
               !performViewerCommand(command, from: side), !performFavoriteCommand(command, from: side)
            {
                pane(side).perform(command)
            }
        }
    }

    /// Commands that open a tool window or another app.
    private func performTool(_ command: PaneCommand, from side: Side) {
        switch command {
        case .search: showSearch()
        case .batchRename: showBatchRename(from: side)
        case .openInTerminal: openInTerminal(from: side)
        default: break
        }
    }

    /// Loads both panes.
    public func start() {
        leftTabs.start()
        rightTabs.start()
    }
}
