import Foundation
import Security

/// Errors of the Connections module.
public enum ConnectionsError: Error, Sendable, LocalizedError {
    /// The saved connections file exists but can't be read. The underlying error is kept.
    case unreadableStore(underlying: any Error)
    /// The saved connections file could not be written.
    case unwritableStore(underlying: any Error)
    /// The saved connections file is from a newer app version.
    case unsupportedStoreVersion(Int)
    /// A Keychain call failed with this `OSStatus`.
    case keychain(OSStatus)
    /// This version of DualPane can't connect with this protocol yet.
    case unsupportedKind(ConnectionKind)

    public var errorDescription: String? {
        switch self {
        case .unreadableStore:
            String(localized: "Saved servers can’t be read.", bundle: .module)
        case .unwritableStore:
            String(localized: "Saved servers can’t be saved.", bundle: .module)
        case .unsupportedStoreVersion:
            String(localized: "Saved servers were written by a newer version of DualPane.", bundle: .module)
        case let .keychain(status):
            String(localized: "Keychain error: \(Self.keychainMessage(status))", bundle: .module)
        case .unsupportedKind:
            String(localized: "This version of DualPane can’t connect to this kind of server yet.", bundle: .module)
        }
    }

    public var failureReason: String? {
        switch self {
        case let .unreadableStore(error), let .unwritableStore(error):
            error.localizedDescription
        case .unsupportedStoreVersion, .keychain, .unsupportedKind:
            nil
        }
    }

    private static func keychainMessage(_ status: OSStatus) -> String {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "\(status)"
    }
}
