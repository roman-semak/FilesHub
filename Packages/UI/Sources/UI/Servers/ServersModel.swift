import Connections
import Core
import Foundation
import Observation
import os
import VFS

/// The saved servers, shared by all windows: the sidebar's "Servers" section and the
/// Connect to Server sheet both show this list.
@MainActor
@Observable
public final class ServersModel {
    /// Saved servers, sorted by name.
    public private(set) var profiles: [ConnectionProfile] = []
    /// Profiles being connected right now (for spinners).
    public private(set) var connecting: Set<ConnectionProfile.ID> = []
    /// Why loading the saved servers failed, if it did.
    public private(set) var loadError: String?

    @ObservationIgnored private let store: ConnectionStore
    @ObservationIgnored let secrets: any SecretStore
    @ObservationIgnored let connector: any ServerConnector
    /// Sign-in for cloud kinds; `nil` hides them (e.g. in tests or a build without client ids).
    @ObservationIgnored let cloud: (any CloudAccounts)?
    static let logger = Logger(subsystem: "app.dualpane", category: "servers")

    /// Creates the model. Call ``load()`` to read the saved servers.
    /// - Parameter cloud: signs in to Google Drive and Dropbox; without it those kinds are hidden.
    public init(
        store: ConnectionStore,
        secrets: any SecretStore,
        connector: any ServerConnector,
        cloud: (any CloudAccounts)? = nil
    ) {
        self.store = store
        self.secrets = secrets
        self.connector = connector
        self.cloud = cloud
    }

    /// Reads the saved servers.
    public func load() async {
        do {
            profiles = try await store.profiles()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
            Self.logger.error("Loading servers failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Adds or updates a server. An edited server is disconnected, so the next use picks up the change.
    public func save(_ profile: ConnectionProfile) async throws {
        let existed = profiles.contains { $0.id == profile.id }
        try await store.save(profile)
        profiles = try await store.profiles()
        if existed {
            await connector.close(profile.id)
        }
    }

    /// Deletes a server, its saved secrets and its connection.
    public func delete(_ profile: ConnectionProfile) async throws {
        await connector.close(profile.id)
        try await store.remove(id: profile.id)
        do {
            try await secrets.removeSecrets(of: profile.id)
        } catch {
            Self.logger.error("Removing secrets failed: \(error.localizedDescription, privacy: .public)")
        }
        profiles = try await store.profiles()
    }

    /// Connects and returns the provider with the folder to show (the profile's start folder, if set).
    public func open(_ profile: ConnectionProfile) async throws -> (provider: any FileSystemProvider, folder: VFSPath) {
        connecting.insert(profile.id)
        defer { connecting.remove(profile.id) }
        let (provider, startFolder) = try await connector.open(profile)
        let folder = profile.startPath.flatMap { try? VFSPath($0) } ?? startFolder
        return (provider, folder)
    }

    /// Closes the connection of a server; its panes reconnect on their next action.
    public func disconnect(_ profile: ConnectionProfile) async {
        await connector.close(profile.id)
    }

    /// Checks the settings with a separate connection.
    public func test(_ profile: ConnectionProfile) async throws {
        try await connector.test(profile)
    }

    /// The saved server a provider belongs to, if any.
    public func profile(for providerID: ProviderID) -> ConnectionProfile? {
        profiles.first { $0.providerID == providerID }
    }
}
