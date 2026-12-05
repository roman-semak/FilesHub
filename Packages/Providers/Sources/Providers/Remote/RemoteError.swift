import Connections
import Foundation

/// Connection-level failures of remote providers. Carried inside `VFSError.underlying` for file
/// operations, or thrown directly while connecting. Never contains secrets.
public enum RemoteError: Error, Sendable, Hashable, LocalizedError, CancellableConnectionError {
    /// The server could not be reached (DNS, refused, timeout). Holds the system's message.
    case unreachable(String)
    /// The server rejected every login attempt.
    case authenticationFailed
    /// The user cancelled a password, passphrase or trust prompt.
    case cancelledByUser
    /// The user (or a `@revoked` entry) rejected the server's host key or certificate.
    case serverNotTrusted
    /// The server's key differs from the saved one and the user didn't accept it.
    case hostKeyChanged
    /// The private key file can't be read or has a format we don't support. Holds the file path.
    case unsupportedKey(path: String, reason: String)
    /// The connection dropped.
    case connectionLost
    /// The server answered something we didn't expect. Holds a short description.
    case protocolError(String)
    /// The server refused the request with a generic failure. Holds the server's message.
    case serverFailure(String)

    public var errorDescription: String? {
        switch self {
        case .unreachable:
            String(localized: "The server can’t be reached.", bundle: .module)
        case .authenticationFailed:
            String(localized: "The server rejected the login.", bundle: .module)
        case .cancelledByUser:
            String(localized: "Connecting was cancelled.", bundle: .module)
        case .serverNotTrusted:
            String(localized: "The server’s identity was not accepted.", bundle: .module)
        case .hostKeyChanged:
            String(
                localized: "The server’s identity has changed. Someone may be intercepting the connection.",
                bundle: .module
            )
        case let .unsupportedKey(path, _):
            String(localized: "The key “\((path as NSString).lastPathComponent)” can’t be used.", bundle: .module)
        case .connectionLost:
            String(localized: "The connection to the server was lost.", bundle: .module)
        case .protocolError:
            String(localized: "The server sent an unexpected response.", bundle: .module)
        case .serverFailure:
            String(localized: "The server couldn’t complete the request.", bundle: .module)
        }
    }

    public var isCancelledByUser: Bool {
        self == .cancelledByUser
    }

    public var failureReason: String? {
        switch self {
        case let .unreachable(message), let .protocolError(message), let .serverFailure(message),
             let .unsupportedKey(_, message):
            message
        default:
            nil
        }
    }
}
