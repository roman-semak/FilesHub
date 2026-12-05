import Core
import Foundation
import VFS

/// A remote file being edited in a local app (F4 on a server). See ``RemoteEditor``.
public struct RemoteEditSession: Sendable, Identifiable, Equatable {
    /// Where the session stands.
    public enum State: Sendable, Equatable {
        /// The server has the latest saved version (`lastUpload` is `nil` until the first upload).
        case synced(lastUpload: Date?)
        /// A saved version is being uploaded.
        case uploading
        /// The file changed on the server since it was downloaded: the user decides.
        case conflict(serverModified: Date?)
        /// The last upload failed (e.g. the connection dropped). The message is localised.
        case failed(String)
    }

    /// Identifies the session.
    public let id: UUID
    /// The server's provider.
    public let providerID: ProviderID
    /// The file on the server.
    public let remotePath: VFSPath
    /// The local copy the app edits.
    public let localPath: VFSPath
    /// Where the session stands.
    public internal(set) var state: State

    /// The file's name.
    public var name: String {
        remotePath.name
    }
}
