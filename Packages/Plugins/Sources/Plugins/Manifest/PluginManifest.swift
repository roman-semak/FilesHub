import Foundation

/// A plugin's `manifest.json`: who it is, which API it was written for, its commands, the
/// permissions it asks for (ADR 0016), and the file systems, network hosts and secrets of a
/// provider plugin (ADR 0019).
///
/// ```json
/// {
///   "id": "example", "name": "Example", "version": "1.0.0", "apiVersion": 1,
///   "commands": [{ "id": "archiveSelection", "title": "Move Selection to Archive", "shortcut": "ctrl+opt+a" }],
///   "permissions": ["operations"]
/// }
/// ```
public struct PluginManifest: Sendable, Equatable {
    /// One command the plugin adds to the palette and the keymap.
    public struct Command: Sendable, Equatable {
        /// Id inside the plugin (letters, digits, `-`, `_`).
        public let id: String
        /// Title shown in the palette and in Settings ▸ Keyboard.
        public let title: String
        /// Default shortcut in `keymap.json` spelling (`"ctrl+opt+a"`), if any. The UI parses it.
        public let shortcut: String?
    }

    /// The newest API version this build understands.
    public static let currentAPIVersion = 1

    /// The plugin's id: lowercase letters, digits, `-` and `_`. It must equal its folder's name.
    public let id: String
    /// Display name.
    public let name: String
    /// The plugin's own version, shown in Settings.
    public let version: String
    /// The ``currentAPIVersion`` the plugin was written for.
    public let apiVersion: Int
    /// A one-line description, if given.
    public let summary: String?
    /// The commands, in manifest order.
    public let commands: [Command]
    /// What the plugin may do beyond reading the context and showing messages.
    public let permissions: Set<PluginPermission>
    /// The only hosts the plugin may reach (HTTPS only). Non-empty exactly when it has the
    /// ``PluginPermission/network`` permission. The user approves this list before enabling it.
    public let hosts: Set<PluginHost>
    /// Secrets the user enters for the plugin.
    public let secrets: [Secret]
    /// File systems the plugin provides.
    public let providers: [Provider]

    /// Whether the plugin declared `permission`.
    public func allows(_ permission: PluginPermission) -> Bool {
        permissions.contains(permission)
    }

    // MARK: Decoding

    /// Reads and validates a manifest.
    /// - Throws: ``PluginManifestError`` naming the first problem.
    public static func decode(_ data: Data) throws(PluginManifestError) -> PluginManifest {
        let file: PluginManifestFile
        do {
            file = try JSONDecoder().decode(PluginManifestFile.self, from: data)
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        let id = try PluginManifestValidator.pluginID(file.id)
        let providers = try PluginManifestValidator.providers(file.providers ?? [])
        let permissions = try PluginManifestValidator.permissions(file.permissions ?? [])
        let hosts = try PluginManifestValidator.hosts(file.hosts ?? [], permissions: permissions)
        return try PluginManifest(
            id: id,
            name: PluginManifestValidator.required(file.name, key: "name"),
            version: PluginManifestValidator.required(file.version, key: "version"),
            apiVersion: PluginManifestValidator.apiVersion(file.apiVersion),
            summary: file.description?.trimmingCharacters(in: .whitespacesAndNewlines),
            commands: PluginManifestValidator.commands(file.commands ?? [], hasProviders: !providers.isEmpty),
            permissions: permissions,
            hosts: hosts,
            secrets: PluginManifestValidator.secrets(file.secrets ?? [], hosts: hosts),
            providers: providers
        )
    }
}

/// `manifest.json` as written: everything optional, so a missing key becomes a clear error.
struct PluginManifestFile: Decodable {
    struct Command: Decodable {
        var id: String?
        var title: String?
        var shortcut: String?
    }

    var id: String?
    var name: String?
    var version: String?
    var apiVersion: Int?
    var description: String?
    var commands: [Command]?
    var permissions: [String]?
    var hosts: [String]?
    var secrets: [Secret]?
    var providers: [Provider]?
}
