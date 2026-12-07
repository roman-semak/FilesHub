import Foundation

/// Why an update check failed.
public enum UpdateError: Error, Sendable, Hashable, LocalizedError {
    /// The configured repository isn't of the form `owner/name`.
    case invalidRepository(String)
    /// The running app's version isn't a parsable version number.
    case invalidCurrentVersion(String)
    /// The request failed before an answer arrived (offline, timeout…). `reason` is the system's text.
    case network(reason: String)
    /// The repository has no published release (GitHub answers 404).
    case noReleases
    /// GitHub refused because of rate limiting (403/429).
    case rateLimited
    /// GitHub answered with another unexpected status.
    case httpStatus(Int)
    /// The answer wasn't the JSON we expected, or its tag isn't a version number.
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidRepository, .invalidCurrentVersion:
            String(localized: "The update check isn’t configured correctly.", bundle: .module)
        case .network:
            String(localized: "GitHub couldn’t be reached. Check your internet connection.", bundle: .module)
        case .noReleases:
            String(localized: "No release has been published yet.", bundle: .module)
        case .rateLimited:
            String(localized: "GitHub is limiting requests right now. Try again later.", bundle: .module)
        case let .httpStatus(code):
            String(localized: "GitHub answered with an unexpected status (\(code)).", bundle: .module)
        case .invalidResponse:
            String(localized: "GitHub’s answer couldn’t be understood.", bundle: .module)
        }
    }

    public var failureReason: String? {
        switch self {
        case let .network(reason): reason
        case let .invalidRepository(value): value
        case let .invalidCurrentVersion(value): value
        default: nil
        }
    }
}
