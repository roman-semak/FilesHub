import Core
import Foundation
import VFS

/// File systems, network approval and secrets of provider plugins (ADR 0019).
public extension PluginManager {
    /// A file system an enabled, loaded plugin offers: a sidebar location.
    struct Location: Identifiable, Hashable, Sendable {
        /// `<pluginId>/<providerId>`.
        public let id: String
        /// The plugin's id.
        public let pluginID: String
        /// The file system's id inside the plugin.
        public let providerID: String
        /// The name shown in the sidebar.
        public let title: String
        /// The plugin's name.
        public let pluginName: String

        init(plugin: PluginManifest, provider: PluginManifest.Provider) {
            id = "\(plugin.id)/\(provider.id)"
            pluginID = plugin.id
            providerID = provider.id
            title = provider.title
            pluginName = plugin.name
        }

        /// The id of the file system's provider, as panes and operations see it.
        public var providerIdentifier: ProviderID {
            ProviderID("plugin:\(id)")
        }
    }

    /// The hosts the user has to approve before `id` may run, sorted: `nil` when the plugin needs
    /// no network or the user already approved exactly this list. A changed list (after an update)
    /// needs approval again.
    func hostsNeedingApproval(for id: String) -> [PluginHost]? {
        guard let plugin = plugins.first(where: { $0.id == id }), !plugin.manifest.hosts.isEmpty else { return nil }
        let hosts = plugin.manifest.hosts.sorted()
        return enablement.approvedHosts(for: id) == hosts.map(\.description) ? nil : hosts
    }

    /// Opens a location: its file system, after checking the root can be read (so a wrong token or
    /// an unreachable server is reported here, like a server that can't connect).
    func open(_ location: Location) async throws -> any FileSystemProvider {
        guard let runtime = runtimes[location.pluginID] else { throw PluginError.notEnabled(location.pluginID) }
        guard let capabilities = await runtime.capabilities(ofProvider: location.providerID) else {
            throw PluginError.noProvider(location.providerID)
        }
        let provider = JSFileSystemProvider(
            runtime: runtime, providerID: location.providerID, capabilities: capabilities, limits: services.limits
        )
        _ = try await provider.stat(.root)
        return provider
    }

    /// Whether the user has entered the plugin's secret `secretID`.
    func isSecretSet(_ secretID: String, of pluginID: String) async -> Bool {
        guard let vault = vault(of: pluginID) else { return false }
        return await vault.isSet(secretID)
    }

    /// Saves (or, for an empty `value`, removes) the plugin's secret in the Keychain.
    func setSecret(_ value: String, for secretID: String, of pluginID: String) async throws {
        guard let vault = vault(of: pluginID) else { return }
        if value.isEmpty {
            try await vault.remove(secretID)
        } else {
            try await vault.set(value, for: secretID)
        }
    }

    /// Whether this app can keep plugin secrets.
    var canStoreSecrets: Bool {
        services.secrets != nil
    }

    private func vault(of pluginID: String) -> PluginSecretVault? {
        plugins.first { $0.id == pluginID }.flatMap { services.vault(for: $0.manifest) }
    }

    /// Stops every runtime: their file systems' pending calls fail and new calls are refused.
    internal func shutDownAll() async {
        let stopping = runtimes.values
        runtimes = [:]
        for runtime in stopping {
            await runtime.shutDown()
        }
    }
}
