import Core
import Foundation

/// A provider folder mounted in Finder. Holds no credentials, so it can be shown and logged.
public struct MountedVolume: Identifiable, Hashable, Sendable {
    /// Unique per mount.
    public let id: UUID
    /// The name Finder shows.
    public let name: String
    /// The provider that is served.
    public let providerID: ProviderID
    /// The provider folder at the volume's root.
    public let root: VFSPath
    /// Where macOS mounted it, e.g. `/Volumes/Photos`.
    public let mountPoint: URL

    /// Creates a value.
    public init(id: UUID = UUID(), name: String, providerID: ProviderID, root: VFSPath, mountPoint: URL) {
        self.id = id
        self.name = name
        self.providerID = providerID
        self.root = root
        self.mountPoint = mountPoint
    }

    /// Whether this mount shows `path` of `provider` (its root or a folder inside).
    public func contains(_ path: VFSPath, of provider: ProviderID) -> Bool {
        provider == providerID && path.hasPrefix(root)
    }
}
