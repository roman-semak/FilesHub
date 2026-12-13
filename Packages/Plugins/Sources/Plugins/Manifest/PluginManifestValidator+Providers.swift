/// The rules for the provider parts of a manifest: network hosts, secrets and file systems (ADR 0019).
extension PluginManifestValidator {
    /// Most hosts one plugin may list.
    static let maxHosts = 16
    /// Most secrets one plugin may declare.
    static let maxSecrets = 8
    /// Most file systems one plugin may provide.
    static let maxProviders = 8

    /// The allow-list. It must be non-empty exactly when the plugin asks for `network`, so a plugin
    /// can't get network access without naming where it goes, and the user always sees a list.
    static func hosts(
        _ entries: [String], permissions: Set<PluginPermission>
    ) throws(PluginManifestError) -> Set<PluginHost> {
        guard entries.count <= maxHosts else { throw .tooManyEntries("hosts") }
        var result = Set<PluginHost>()
        for entry in entries {
            guard let host = PluginHost(entry) else { throw .invalidHost(entry) }
            result.insert(host)
        }
        if permissions.contains(.network), result.isEmpty {
            throw .networkWithoutHosts
        }
        if !permissions.contains(.network), !result.isEmpty {
            throw .hostsWithoutNetwork
        }
        return result
    }

    static func secrets(
        _ entries: [PluginManifestFile.Secret], hosts: Set<PluginHost>
    ) throws(PluginManifestError) -> [PluginManifest.Secret] {
        guard entries.count <= maxSecrets else { throw .tooManyEntries("secrets") }
        var seen = Set<String>()
        var result: [PluginManifest.Secret] = []
        for entry in entries {
            let id = try required(entry.id, key: "secrets.id")
            guard isValidID(id, allowsUppercase: true) else { throw .invalidSecretID(id) }
            guard seen.insert(id).inserted else { throw .duplicateSecretID(id) }
            let title = try required(entry.title, key: "secrets.\(id).title")
            var secretHosts = Set<PluginHost>()
            for text in entry.hosts ?? [] {
                // A secret goes only to hosts the user approved for the whole plugin.
                guard let host = PluginHost(text), hosts.contains(host) else {
                    throw .secretHostNotListed(secret: id, host: text)
                }
                secretHosts.insert(host)
            }
            guard !secretHosts.isEmpty else { throw .missingKey("secrets.\(id).hosts") }
            result.append(PluginManifest.Secret(id: id, title: title, hosts: secretHosts))
        }
        return result
    }

    static func providers(
        _ entries: [PluginManifestFile.Provider]
    ) throws(PluginManifestError) -> [PluginManifest.Provider] {
        guard entries.count <= maxProviders else { throw .tooManyEntries("providers") }
        var seen = Set<String>()
        var result: [PluginManifest.Provider] = []
        for entry in entries {
            let id = try required(entry.id, key: "providers.id")
            guard isValidID(id, allowsUppercase: true) else { throw .invalidProviderID(id) }
            guard seen.insert(id).inserted else { throw .duplicateProviderID(id) }
            let title = try required(entry.title, key: "providers.\(id).title")
            result.append(PluginManifest.Provider(id: id, title: title))
        }
        return result
    }
}
