import Foundation

/// How lines end in a file. The editor works with `\n` and converts back on save, so a Windows
/// file stays a Windows file.
/// The case names are the usual two-letter ones (LF, CR), hence the lint exceptions.
public enum LineEnding: String, CaseIterable, Sendable, Hashable {
    /// Unix and macOS: `\n`.
    case lf // swiftlint:disable:this identifier_name
    /// Windows: `\r\n`.
    case crlf
    /// Classic Mac OS: `\r`.
    case cr // swiftlint:disable:this identifier_name

    /// The characters of the ending.
    public var characters: String {
        switch self {
        case .lf: "\n"
        case .crlf: "\r\n"
        case .cr: "\r"
        }
    }

    /// The short name shown in the status bar.
    public var displayName: String {
        switch self {
        case .lf: "LF"
        case .crlf: "CRLF"
        case .cr: "CR"
        }
    }

    /// The ending used most often in `text`; `.lf` when there are no line breaks.
    public static func detect(in text: String) -> LineEnding {
        var counts: [LineEnding: Int] = [:]
        var previousWasCR = false
        // Unicode scalars, not Characters: Swift treats "\r\n" as one Character.
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n":
                if previousWasCR {
                    counts[.cr, default: 0] -= 1
                    counts[.crlf, default: 0] += 1
                } else {
                    counts[.lf, default: 0] += 1
                }
                previousWasCR = false
            case "\r":
                counts[.cr, default: 0] += 1
                previousWasCR = true
            default:
                previousWasCR = false
            }
        }
        return [LineEnding.lf, .crlf, .cr].max { counts[$0, default: 0] < counts[$1, default: 0] } ?? .lf
    }

    /// `text` with every line break (`\r\n`, `\r`, `\n`) turned into `\n`.
    public static func normalize(_ text: String) -> String {
        // Scalars and NSString, not Characters: to Swift "\r\n" is one Character that neither
        // contains "\r" nor equals "\n".
        guard text.unicodeScalars.contains("\r") else { return text }
        return (text as NSString)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// `text` (with `\n` breaks) using this ending.
    public func apply(to text: String) -> String {
        self == .lf ? text : (text as NSString).replacingOccurrences(of: "\n", with: characters)
    }
}
