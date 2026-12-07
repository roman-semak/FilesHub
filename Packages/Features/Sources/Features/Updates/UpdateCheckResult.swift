import Foundation

/// The outcome of a successful update check.
public enum UpdateCheckResult: Sendable, Equatable {
    /// The running version is the newest one (or newer, e.g. a development build).
    case upToDate(current: String)
    /// A newer release exists.
    case available(current: String, release: GitHubRelease)
}
