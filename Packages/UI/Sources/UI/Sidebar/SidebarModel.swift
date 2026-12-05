import Core
import Observation

/// Contents of the window sidebar. The app fills in favorites and volumes (only it knows which
/// provider is the local disk); the window records recent folders as panes navigate.
@MainActor
@Observable
public final class SidebarModel {
    /// Fixed places such as Home and Downloads.
    public var favorites: [SidebarItem]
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

    /// Records that a pane opened `path`.
    public func noteVisit(_ path: VFSPath) {
        recents.removeAll { $0 == path }
        recents.insert(path, at: 0)
        if recents.count > Self.recentLimit {
            recents.removeLast(recents.count - Self.recentLimit)
        }
    }
}
