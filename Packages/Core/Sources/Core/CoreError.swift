import Foundation

/// Errors raised by the Core module.
public enum CoreError: Error, Hashable, Sendable, LocalizedError {
    /// A path string that does not start with `/`.
    case notAbsolute(String)
    /// A path component that is empty, `.`, `..` or contains `/`.
    case invalidName(String)

    public var errorDescription: String? {
        switch self {
        case let .notAbsolute(path):
            String(localized: "The path “\(path)” is not absolute.", bundle: .module)
        case let .invalidName(name):
            String(localized: "“\(name)” is not a valid file name.", bundle: .module)
        }
    }
}
