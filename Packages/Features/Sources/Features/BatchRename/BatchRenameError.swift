import Foundation

/// Why the batch rename rules can't be applied. The sheet shows it and disables Rename.
public enum BatchRenameError: Error, Sendable, Equatable, LocalizedError {
    /// A `[` without its `]`. Write `[[` for a literal `[`.
    case unclosedBracket
    /// `[X]` is not a known token.
    case unknownToken(String)
    /// The range of `[N…]` or `[E…]` can't be read, e.g. `[N0]` or `[N2-x]`.
    case invalidRange(String)
    /// The settings of `[C:…]` can't be read.
    case invalidCounter(String)
    /// The find pattern is not a valid regular expression.
    case invalidRegex(String)

    public var errorDescription: String? {
        switch self {
        case .unclosedBracket:
            String(localized: "A “[” has no matching “]”. Type “[[” for a literal “[”.", bundle: .module)
        case let .unknownToken(token):
            String(localized: "“\(token)” is not a known token.", bundle: .module)
        case let .invalidRange(token):
            String(localized: "The range in “\(token)” is not valid.", bundle: .module)
        case let .invalidCounter(token):
            String(localized: "The counter settings in “\(token)” are not valid.", bundle: .module)
        case let .invalidRegex(detail):
            String(localized: "The regular expression is not valid: \(detail)", bundle: .module)
        }
    }
}
