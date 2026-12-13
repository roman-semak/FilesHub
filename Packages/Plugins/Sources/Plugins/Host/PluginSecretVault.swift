import Connections
import CryptoKit
import Foundation

/// The Keychain secrets of one plugin (ADR 0019). It is made for one plugin id and only answers
/// for the secrets that plugin's manifest declares, so a script can't reach another plugin's
/// secrets or the app's server passwords. Values never leave Swift except inside requests to the
/// secret's own hosts (``PluginFetcher``).
public struct PluginSecretVault: PluginSecretSource {
    private let store: any SecretStore
    private let pluginID: String
    private let declared: Set<String>

    /// Creates the vault of `manifest`'s plugin on `store` (the Keychain in the app).
    public init(store: any SecretStore, manifest: PluginManifest) {
        self.store = store
        pluginID = manifest.id
        declared = Set(manifest.secrets.map(\.id))
    }

    public func value(of secretID: String) async throws -> String? {
        guard declared.contains(secretID) else { return nil }
        return try await store.secret(for: key(secretID))
    }

    /// Whether the user has set the secret.
    public func isSet(_ secretID: String) async -> Bool {
        await (try? value(of: secretID))?.isEmpty == false
    }

    /// Saves the secret (Settings ▸ Plugins).
    public func set(_ value: String, for secretID: String) async throws {
        guard declared.contains(secretID) else { return }
        try await store.setSecret(value, for: key(secretID))
    }

    /// Removes the secret.
    public func remove(_ secretID: String) async throws {
        try await store.removeSecret(for: key(secretID))
    }

    /// The Keychain key: a UUID derived from the plugin and secret ids, so Keychain accounts stay
    /// `<uuid>/plugin-secret` like every other secret and reveal neither id.
    func key(_ secretID: String) -> SecretKey {
        SecretKey(profileID: Self.uuid(pluginID: pluginID, secretID: secretID), kind: .pluginSecret)
    }

    static func uuid(pluginID: String, secretID: String) -> UUID {
        // NUL separators: ids can't contain NUL, so different pairs never hash the same input.
        let digest = SHA256.hash(data: Data("dualpane.plugin-secret\u{0}\(pluginID)\u{0}\(secretID)".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // version 5 style (name-based)
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC 4122 variant
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}
