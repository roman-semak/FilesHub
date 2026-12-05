import Foundation

/// OAuth failures. Never contains a token or code.
public enum OAuthError: Error, Sendable, Hashable, LocalizedError {
    /// The user closed the sign-in window or denied access.
    case cancelled
    /// The redirect didn't carry our `state`: possibly forged, so it is ignored.
    case stateMismatch
    /// The service answered with an OAuth error, e.g. `invalid_client`.
    case service(code: String, description: String?)
    /// The saved sign-in is no longer valid (revoked, expired, password changed): sign in again.
    case reauthorizationRequired
    /// The answer wasn't what OAuth promises.
    case invalidResponse(String)
    /// This build has no client id for the service (see `Secrets.xcconfig`).
    case notConfigured

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            String(localized: "Signing in was cancelled.", bundle: .module)
        case .stateMismatch:
            String(localized: "The sign-in answer didn’t match the request and was ignored.", bundle: .module)
        case .service:
            String(localized: "The service refused the sign-in.", bundle: .module)
        case .reauthorizationRequired:
            String(localized: "You need to sign in again.", bundle: .module)
        case .invalidResponse:
            String(localized: "The service sent an unexpected answer.", bundle: .module)
        case .notConfigured:
            String(localized: "This version of DualPane isn’t set up for this service.", bundle: .module)
        }
    }

    public var failureReason: String? {
        switch self {
        case let .service(code, description): description ?? code
        case let .invalidResponse(message): message
        default: nil
        }
    }
}
