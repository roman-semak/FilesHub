import Foundation

/// Why mounting or unmounting failed.
public enum MountError: Error, Sendable, LocalizedError, Equatable {
    /// The local WebDAV server could not start.
    case serverFailed
    /// macOS refused the mount (the status is NetFS's, for diagnostics).
    case mountFailed(name: String, status: Int32)
    /// The volume is in use (an open file, a Terminal in it) and was not unmounted.
    case busy(name: String)
    /// The location is already mounted.
    case alreadyMounted(name: String)

    public var errorDescription: String? {
        switch self {
        case .serverFailed:
            String(localized: "DualPane couldn’t start its local file server.", bundle: .module)
        case let .mountFailed(name, _):
            String(localized: "macOS couldn’t mount “\(name)”.", bundle: .module)
        case let .busy(name):
            String(localized: "“\(name)” is in use and can’t be unmounted.", bundle: .module)
        case let .alreadyMounted(name):
            String(localized: "“\(name)” is already mounted.", bundle: .module)
        }
    }

    public var failureReason: String? {
        switch self {
        case let .mountFailed(_, status):
            String(localized: "Error code: \(Int(status))", bundle: .module)
        case .busy:
            String(localized: "Close the files and windows that use it, then try again.", bundle: .module)
        case .serverFailed, .alreadyMounted:
            nil
        }
    }
}
