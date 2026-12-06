import Foundation

/// Errors of the themes feature.
public enum ThemeError: Error, Sendable, Hashable, LocalizedError {
    /// The file is not valid JSON or has a value of the wrong kind. `detail` says where.
    case invalidFile(detail: String)
    /// The file could not be read or written. `reason` is the system's explanation.
    case fileAccess(reason: String)
    /// Built-in themes can't be changed or deleted; duplicate them instead.
    case builtInIsReadOnly
    /// No theme has this id.
    case notFound(id: String)

    public var errorDescription: String? {
        switch self {
        case .invalidFile:
            String(localized: "The theme file isn’t valid.", bundle: .module)
        case .fileAccess:
            String(localized: "The theme file could not be read or saved.", bundle: .module)
        case .builtInIsReadOnly:
            String(localized: "Built-in themes can’t be changed. Duplicate the theme to edit it.", bundle: .module)
        case .notFound:
            String(localized: "The theme no longer exists.", bundle: .module)
        }
    }

    public var failureReason: String? {
        switch self {
        case let .invalidFile(detail): detail
        case let .fileAccess(reason): reason
        default: nil
        }
    }
}

/// A theme file that was skipped while loading, with the reason. Shown in Settings ▸ Appearance.
public struct ThemeIssue: Sendable, Hashable, Identifiable {
    /// The file's name (e.g. `Midnight.json`).
    public let fileName: String
    /// What is wrong with it.
    public let error: ThemeError

    public var id: String {
        fileName
    }

    /// Creates an issue.
    public init(fileName: String, error: ThemeError) {
        self.fileName = fileName
        self.error = error
    }

    /// One line for the user: the file and the reason.
    public var message: String {
        let reason = error.failureReason ?? error.errorDescription ?? ""
        return String(localized: "“\(fileName)” was skipped: \(reason)", bundle: .module)
    }
}
