import Foundation

/// Errors of the search feature. Listing errors of the root folder are passed through as they are
/// (usually a `VFSError`); unreadable subfolders and files are skipped, not reported as errors.
public enum SearchError: Error, Sendable, LocalizedError {
    /// A regular expression or glob could not be compiled. `reason` is the system's explanation.
    case invalidPattern(String, reason: String)
    /// The index (Spotlight) could not run the query.
    case indexUnavailable

    public var errorDescription: String? {
        switch self {
        case let .invalidPattern(pattern, _):
            String(localized: "“\(pattern)” is not a valid pattern.", bundle: .module)
        case .indexUnavailable:
            String(localized: "Spotlight could not run this search.", bundle: .module)
        }
    }

    public var failureReason: String? {
        switch self {
        case let .invalidPattern(_, reason): reason
        case .indexUnavailable: nil
        }
    }
}
