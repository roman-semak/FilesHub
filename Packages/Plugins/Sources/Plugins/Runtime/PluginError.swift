import Foundation

/// Why loading a plugin or running one of its commands failed.
public enum PluginError: Error, Sendable, Equatable, LocalizedError {
    /// The script threw (or had a syntax error). The JavaScript message and line are attached.
    case javaScript(message: String, line: Int?)
    /// The script ran longer than the time limit and was stopped.
    case timedOut(seconds: Double)
    /// This macOS has no way to stop a runaway script, so plugins don't run at all.
    case timeLimitUnavailable
    /// The plugin isn't enabled (or failed to load).
    case notEnabled(String)
    /// The manifest lists the command but the script never registered a handler for it.
    case noHandler(String)
    /// The script registered a handler for a command the manifest doesn't list.
    case undeclaredCommand(String)
    /// The plugin used an API that needs a permission its manifest doesn't declare.
    case permissionDenied(PluginPermission)
    /// An API function got arguments it can't use.
    case invalidArgument(function: String, reason: String)
    /// A requested operation can't be turned into a request (bad path, no Trash, invalid name).
    case invalidRequest(String)
    /// The manifest lists a file system the script never registered.
    case noProvider(String)
    /// The script registered a file system the manifest doesn't list.
    case undeclaredProvider(String)
    /// A file system lacks a method it needs (`list`, `stat`, `read`, or part of the write group).
    case incompleteProvider(id: String, missing: String)

    public var errorDescription: String? {
        switch self {
        case let .javaScript(message, line?):
            String(localized: "JavaScript error on line \(line): \(message)", bundle: .module)
        case let .javaScript(message, nil):
            String(localized: "JavaScript error: \(message)", bundle: .module)
        case let .timedOut(seconds):
            String(
                localized: "The script ran longer than \(seconds.formatted()) seconds and was stopped.",
                bundle: .module
            )
        case .timeLimitUnavailable:
            String(localized: "Plugins can’t run on this system: scripts couldn’t be time-limited.", bundle: .module)
        case let .notEnabled(id):
            String(localized: "The plugin “\(id)” isn’t enabled.", bundle: .module)
        case let .noHandler(id):
            String(localized: "The script has no handler for the command “\(id)”.", bundle: .module)
        case let .undeclaredCommand(id):
            String(localized: "The script registers “\(id)”, which manifest.json doesn’t list.", bundle: .module)
        case let .permissionDenied(permission):
            String(
                localized: "The plugin needs the “\(permission.rawValue)” permission in manifest.json.",
                bundle: .module
            )
        case let .invalidArgument(function, reason):
            String(localized: "dualpane.\(function): \(reason)", bundle: .module)
        case let .invalidRequest(reason):
            reason
        default:
            providerDescription
        }
    }

    /// Descriptions of the provider errors (ADR 0019).
    private var providerDescription: String {
        switch self {
        case let .noProvider(id):
            String(localized: "The script never registers the file system “\(id)”.", bundle: .module)
        case let .undeclaredProvider(id):
            String(
                localized: "The script registers the file system “\(id)”, which manifest.json doesn’t list.",
                bundle: .module
            )
        case let .incompleteProvider(id, missing):
            String(localized: "The file system “\(id)” has no “\(missing)” function.", bundle: .module)
        default:
            ""
        }
    }
}
