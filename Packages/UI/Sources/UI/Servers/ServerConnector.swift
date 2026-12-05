import Connections
import Core
import VFS

/// Opens saved servers for the UI. The app implements it, because only the app knows the
/// concrete providers (CLAUDE.md: UI never talks to a concrete provider).
@MainActor
public protocol ServerConnector: AnyObject {
    /// Connects (reusing the live provider of the profile if there is one) and returns the
    /// provider with the folder the server starts in.
    func open(_ profile: ConnectionProfile) async throws -> (provider: any FileSystemProvider, startFolder: VFSPath)
    /// Closes and forgets the profile's provider (after editing, deleting or "Disconnect").
    func close(_ profileID: ConnectionProfile.ID) async
    /// Connects a separate, throwaway provider to check the settings ("Test Connection").
    func test(_ profile: ConnectionProfile) async throws
}
