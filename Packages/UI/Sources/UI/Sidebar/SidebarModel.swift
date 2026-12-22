import Core
import Observation

/// Contents of the window sidebar. The app fills in favorites and volumes (only it knows which
/// provider is the local disk); the window records recent folders as panes navigate.
@MainActor
@Observable
public final class SidebarModel {
    /// Fixed places such as Home and Downloads.
    public var favorites: [SidebarItem]
    /// Folders the user pinned, shown after ``favorites``.
    public private(set) var pinned: [SidebarItem] = []
    /// Called after the user pins or unpins a folder, with the pinned paths in order (the app saves them).
    @ObservationIgnored public var onPinnedChange: (@MainActor ([VFSPath]) -> Void)?
    /// Mounted volumes. The app keeps this current as disks come and go.
    public var volumes: [SidebarItem]
    /// Recently visited folders, most recent first.
    public private(set) var recents: [VFSPath] = []

    /// How many recent folders are kept.
    static let recentLimit = 10

    /// Creates a sidebar.
    public init(favorites: [SidebarItem] = [], volumes: [SidebarItem] = []) {
        self.favorites = favorites
        self.volumes = volumes
    }

    /// The standard favorites followed by the pinned folders: what the sidebar's Favorites section and the Go menu
    /// show.
    public var allFavorites: [SidebarItem] {
        favorites + pinned
    }

    /// Whether `path` is already in Favorites, as a standard place or as a pinned folder.
    public func isFavorite(_ path: VFSPath) -> Bool {
        allFavorites.contains { $0.path == path }
    }

    /// Whether `path` is a pinned folder (only those can be removed).
    public func isPinned(_ path: VFSPath) -> Bool {
        pinned.contains { $0.path == path }
    }

    /// Pins folders. A path that is already a favorite is skipped.
    /// - Parameter notify: `false` when restoring the saved list, which needs no saving again.
    public func pin(_ paths: [VFSPath], notify: Bool = true) {
        var changed = false
        for path in paths where !isFavorite(path) {
            let title = path.isRoot ? "/" : path.name
            pinned.append(SidebarItem(path: path, title: title, systemImage: "folder"))
            changed = true
        }
        if changed, notify {
            onPinnedChange?(pinned.map(\.path))
        }
    }

    /// Removes a pinned folder from Favorites. Standard places can't be removed.
    public func unpin(_ path: VFSPath) {
        guard isPinned(path) else { return }
        pinned.removeAll { $0.path == path }
        onPinnedChange?(pinned.map(\.path))
    }

    /// Records that a pane opened `path`.
    public func noteVisit(_ path: VFSPath) {
        recents.removeAll { $0 == path }
        recents.insert(path, at: 0)
        if recents.count > Self.recentLimit {
            recents.removeLast(recents.count - Self.recentLimit)
        }
    }
}
