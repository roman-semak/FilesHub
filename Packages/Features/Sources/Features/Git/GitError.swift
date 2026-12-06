import Foundation

/// Errors of the Git status feature. The pane never shows them: Git status is a hint, so a failure
/// hides the column and is logged.
public enum GitError: Error, Sendable, Equatable, LocalizedError {
    /// No usable `git` binary (the Command Line Tools aren't installed).
    case gitUnavailable
    /// `git` could not be started. `reason` is the system's explanation.
    case launchFailed(reason: String)
    /// `git` took longer than allowed and was stopped.
    case timedOut
    /// `git` exited with a non-zero status (e.g. 128: not a repository).
    case failed(status: Int32)
    /// The output didn't follow the porcelain v2 format. `record` is the line that didn't parse.
    case malformedOutput(record: String)

    public var errorDescription: String? {
        switch self {
        case .gitUnavailable:
            String(localized: "Git isn’t installed.", bundle: .module)
        case .launchFailed:
            String(localized: "Git could not be started.", bundle: .module)
        case .timedOut:
            String(localized: "Git took too long to answer.", bundle: .module)
        case let .failed(status):
            String(localized: "Git failed with status \(Int(status)).", bundle: .module)
        case .malformedOutput:
            String(localized: "Git’s output could not be read.", bundle: .module)
        }
    }

    public var failureReason: String? {
        switch self {
        case let .launchFailed(reason): reason
        default: nil
        }
    }
}
