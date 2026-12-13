import Foundation

/// The rules a manifest must follow. Ids are restricted so `plugin.<pluginId>.<commandId>`
/// (the keymap and palette id) can always be split back into its two parts.
enum PluginManifestValidator {
    /// Longest plugin or command id.
    static let maxIDLength = 64

    static func pluginID(_ value: String?) throws(PluginManifestError) -> String {
        let id = try required(value, key: "id")
        guard isValidID(id, allowsUppercase: false) else { throw .invalidPluginID(id) }
        return id
    }

    static func required(_ value: String?, key: String) throws(PluginManifestError) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { throw .missingKey(key) }
        return trimmed
    }

    static func apiVersion(_ value: Int?) throws(PluginManifestError) -> Int {
        guard let value else { throw .missingKey("apiVersion") }
        guard (1 ... PluginManifest.currentAPIVersion).contains(value) else {
            throw .unsupportedAPIVersion(value)
        }
        return value
    }

    /// The commands. A plugin may have none only if it provides a file system.
    static func commands(
        _ entries: [PluginManifestFile.Command], hasProviders: Bool = false
    ) throws(PluginManifestError) -> [PluginManifest.Command] {
        guard !entries.isEmpty || hasProviders else { throw .noCommands }
        var seen = Set<String>()
        var result: [PluginManifest.Command] = []
        for entry in entries {
            let id = try required(entry.id, key: "commands.id")
            guard isValidID(id, allowsUppercase: true) else { throw .invalidCommandID(id) }
            guard seen.insert(id).inserted else { throw .duplicateCommandID(id) }
            let title = try required(entry.title, key: "commands.\(id).title")
            let shortcut = entry.shortcut?.trimmingCharacters(in: .whitespaces)
            result.append(PluginManifest.Command(
                id: id,
                title: title,
                shortcut: shortcut?.isEmpty == true ? nil : shortcut
            ))
        }
        return result
    }

    static func permissions(_ names: [String]) throws(PluginManifestError) -> Set<PluginPermission> {
        var result = Set<PluginPermission>()
        for name in names {
            guard let permission = PluginPermission(rawValue: name) else { throw .unknownPermission(name) }
            result.insert(permission)
        }
        return result
    }

    /// ASCII letters (lowercase only for plugin ids), digits, `-` and `_`, starting with a letter
    /// or digit. No dots: they separate the parts of `plugin.<pluginId>.<commandId>`.
    static func isValidID(_ id: String, allowsUppercase: Bool) -> Bool {
        guard (1 ... maxIDLength).contains(id.count), let first = id.unicodeScalars.first else { return false }
        let allowed = { (scalar: Unicode.Scalar) -> Bool in
            switch scalar {
            case "a" ... "z", "0" ... "9", "-", "_": true
            case "A" ... "Z": allowsUppercase
            default: false
            }
        }
        return id.unicodeScalars.allSatisfy(allowed) && first != "-" && first != "_"
    }
}
