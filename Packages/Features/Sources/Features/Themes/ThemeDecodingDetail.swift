import Foundation

/// Turns a `DecodingError` into a short, readable explanation such as
/// `colors.text: “blue” is not a color…`, so the user knows which key of a theme file to fix.
enum ThemeDecodingDetail {
    static func describe(_ error: DecodingError) -> String {
        switch error {
        case let .dataCorrupted(context):
            // Colors carry a localized message; Foundation's own messages (bad `base`/`density`
            // values) are English developer text, so they are replaced.
            located(context, context.codingPath.count > 1 ? context.debugDescription : String(
                localized: "The value isn’t one of the allowed ones.", bundle: .module
            ))
        case let .typeMismatch(_, context), let .valueNotFound(_, context):
            located(context, String(localized: "The value has the wrong type.", bundle: .module))
        case let .keyNotFound(key, context):
            located(context, String(localized: "“\(key.stringValue)” is missing.", bundle: .module))
        @unknown default:
            String(localized: "The file isn’t valid JSON.", bundle: .module)
        }
    }

    private static func located(_ context: DecodingError.Context, _ message: String) -> String {
        let path = context.codingPath.map(\.stringValue).joined(separator: ".")
        // A file that isn't JSON at all has no coding path; the underlying parser message is noise.
        guard !path.isEmpty else {
            return context.underlyingError == nil
                ? message
                : String(localized: "The file isn’t valid JSON.", bundle: .module)
        }
        return "\(path): \(message)"
    }
}
