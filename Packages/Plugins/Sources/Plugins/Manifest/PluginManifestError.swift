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
    /// `commands` is missing or empty.
    case noCommands
    /// A command id has characters other than letters, digits, `-`, `_`.
    case invalidCommandID(String)
    /// Two commands share an id.
    case duplicateCommandID(String)
    /// A permission this version doesn't know.
    case unknownPermission(String)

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
        case .noCommands: String(localized: "The plugin has no commands.", bundle: .module)
        case let .invalidCommandID(id): String(localized: "“\(id)” isn’t a valid command id.", bundle: .module)
        case let .duplicateCommandID(id): String(localized: "The command id “\(id)” is used twice.", bundle: .module)
        case let .unknownPermission(name): String(localized: "Unknown permission “\(name)”.", bundle: .module)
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
