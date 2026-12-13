import Connections

/// What the host gives provider plugins (ADR 0019): the HTTP transport, the Keychain and the
/// limits. The default is no network and no secrets, which is all command plugins need.
public struct PluginServices: Sendable {
    /// Sends the requests that passed the allow-list.
    public var transport: any PluginHTTPTransport
    /// Where the plugins' secrets are kept (the Keychain in the app), `nil` for none.
    public var secrets: (any SecretStore)?
    /// Time and size limits.
    public var limits: PluginLimits

    /// Creates services.
    public init(
        transport: any PluginHTTPTransport = NoNetworkTransport(), secrets: (any SecretStore)? = nil,
        limits: PluginLimits = PluginLimits()
    ) {
        self.transport = transport
        self.secrets = secrets
        self.limits = limits
    }

    /// The fetcher of one plugin: its own allow-list and only its own secrets.
    func fetcher(for manifest: PluginManifest) -> PluginFetcher {
        let source: any PluginSecretSource = secrets.map { PluginSecretVault(store: $0, manifest: manifest) }
            ?? NoPluginSecrets()
        return PluginFetcher(manifest: manifest, transport: transport, secrets: source, limits: limits)
    }

    /// The vault of one plugin, `nil` without a secret store.
    public func vault(for manifest: PluginManifest) -> PluginSecretVault? {
        secrets.map { PluginSecretVault(store: $0, manifest: manifest) }
    }
}
