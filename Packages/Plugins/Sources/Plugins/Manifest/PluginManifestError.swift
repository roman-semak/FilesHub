import Foundation

/// Why a plugin folder was skipped. The other plugins still load.
public enum PluginManifestError: Error, Sendable, Equatable, LocalizedError {
    /// `manifest.json` is missing.
    case missingManifest
    /// `main.js` is missing or isn't UTF-8 text.
    case missingScript
    /// A file is larger than the limit.
    case fileTooLarge(String)
    /// The manifest isn't valid JSON or has the wrong shape; the reason is attached.
    case unreadable(String)
    /// A required key is missing or empty.
    case missingKey(String)
    /// The id has characters other than `a-z`, `0-9`, `-`, `_`.
    case invalidPluginID(String)
    /// The id doesn't match the folder's name.
    case folderMismatch(id: String, folder: String)
    /// Another folder already has this id.
    case duplicatePluginID(String)
    /// The plugin needs a newer DualPane.
    case unsupportedAPIVersion(Int)
    /// `commands` is missing or empty, and the plugin provides no file system either.
    case noCommands
    /// A command id has characters other than letters, digits, `-`, `_`.
    case invalidCommandID(String)
    /// Two commands share an id.
    case duplicateCommandID(String)
    /// A permission this version doesn't know.
    case unknownPermission(String)
    /// A `hosts` entry isn't a plain host name or IPv4 address with an optional port.
    case invalidHost(String)
    /// The `network` permission without any `hosts`.
    case networkWithoutHosts
    /// `hosts` without the `network` permission.
    case hostsWithoutNetwork
    /// A secret id has characters other than letters, digits, `-`, `_`.
    case invalidSecretID(String)
    /// Two secrets share an id.
    case duplicateSecretID(String)
    /// A secret names a host that isn't in `hosts`.
    case secretHostNotListed(secret: String, host: String)
    /// A file system id has characters other than letters, digits, `-`, `_`.
    case invalidProviderID(String)
    /// Two file systems share an id.
    case duplicateProviderID(String)
    /// A list (`hosts`, `secrets`, `providers`) is longer than allowed.
    case tooManyEntries(String)

    public var errorDescription: String? {
        switch self {
        case .missingManifest: String(localized: "manifest.json is missing.", bundle: .module)
        case .missingScript: String(localized: "main.js is missing or isn’t UTF-8 text.", bundle: .module)
        case let .fileTooLarge(name): String(localized: "\(name) is too large.", bundle: .module)
        case let .unreadable(reason): String(localized: "manifest.json can’t be read: \(reason)", bundle: .module)
        case let .missingKey(key): String(localized: "manifest.json has no “\(key)”.", bundle: .module)
        case let .invalidPluginID(id):
            String(
                localized: "“\(id)” isn’t a valid plugin id (use a–z, 0–9, “-” and “_”).", bundle: .module
            )
        case let .folderMismatch(id, folder):
            String(localized: "The plugin id “\(id)” doesn’t match its folder “\(folder)”.", bundle: .module)
        case let .duplicatePluginID(id):
            String(localized: "Another plugin already uses the id “\(id)”.", bundle: .module)
        case let .unsupportedAPIVersion(version):
            String(
                localized: "The plugin needs plugin API \(version), which this DualPane doesn’t have.",
                bundle: .module
            )
        case .noCommands: String(localized: "The plugin has no commands or file systems.", bundle: .module)
        case let .invalidCommandID(id): String(localized: "“\(id)” isn’t a valid command id.", bundle: .module)
        case let .duplicateCommandID(id): String(localized: "The command id “\(id)” is used twice.", bundle: .module)
        case let .unknownPermission(name): String(localized: "Unknown permission “\(name)”.", bundle: .module)
        default: providerDescription
        }
    }
}

private extension PluginManifestError {
    /// Descriptions of the provider-related problems (ADR 0019).
    var providerDescription: String {
        switch self {
        case let .invalidHost(host):
            String(
                localized: "“\(host)” isn’t a valid host (use a name or IPv4 address, optionally with :port).",
                bundle: .module
            )
        case .networkWithoutHosts:
            String(localized: "The “network” permission needs a list of “hosts”.", bundle: .module)
        case .hostsWithoutNetwork:
            String(localized: "“hosts” needs the “network” permission.", bundle: .module)
        case let .invalidSecretID(id): String(localized: "“\(id)” isn’t a valid secret id.", bundle: .module)
        case let .duplicateSecretID(id): String(localized: "The secret id “\(id)” is used twice.", bundle: .module)
        case let .secretHostNotListed(secret, host):
            String(localized: "The secret “\(secret)” names “\(host)”, which isn’t in “hosts”.", bundle: .module)
        case let .invalidProviderID(id): String(localized: "“\(id)” isn’t a valid file system id.", bundle: .module)
        case let .duplicateProviderID(id):
            String(localized: "The file system id “\(id)” is used twice.", bundle: .module)
        case let .tooManyEntries(key): String(localized: "“\(key)” has too many entries.", bundle: .module)
        default: ""
        }
    }
}

/// A plugin folder that was skipped, and why.
public struct PluginIssue: Sendable, Equatable, Identifiable {
    /// The folder's name.
    public let folder: String
    /// What is wrong.
    public let error: PluginManifestError

    /// Creates an issue.
    public init(folder: String, error: PluginManifestError) {
        self.folder = folder
        self.error = error
    }

    public var id: String {
        folder
    }
}
