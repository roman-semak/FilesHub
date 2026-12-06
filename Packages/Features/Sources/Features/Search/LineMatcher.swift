import Foundation

/// A compiled ``ContentPattern`` that finds a match inside one line of text.
struct LineMatcher: Sendable {
    private enum Storage: Sendable {
        case text(String, String.CompareOptions)
        case regex(NSRegularExpression)
    }

    private let storage: Storage

    /// Longest preview shown for a content hit.
    static let previewLength = 160
    /// Characters kept before the match in a shortened preview.
    static let previewContext = 40

    /// - Throws: ``SearchError/invalidPattern(_:reason:)`` for a broken regex.
    init(_ pattern: ContentPattern) throws(SearchError) {
        if pattern.isRegex {
            storage = try .regex(NameMatcher.compile(
                pattern.text, original: pattern.text, caseSensitive: pattern.isCaseSensitive
            ))
        } else {
            storage = .text(pattern.text, pattern.isCaseSensitive ? [] : [.caseInsensitive])
        }
    }

    /// The range of the first match in `line`, if any.
    func firstMatch(in line: String) -> Range<String.Index>? {
        switch storage {
        case let .text(text, options):
            return line.range(of: text, options: options)
        case let .regex(regex):
            guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else {
                return nil
            }
            return Range(match.range, in: line)
        }
    }

    /// The line shortened to ``previewLength`` characters around `match`, with tabs as spaces.
    static func preview(of line: String, around match: Range<String.Index>) -> String {
        let before = line.distance(from: line.startIndex, to: match.lowerBound)
        let startOffset = max(0, before - previewContext)
        let start = line.index(line.startIndex, offsetBy: startOffset)
        let end = line.index(start, offsetBy: previewLength, limitedBy: line.endIndex) ?? line.endIndex
        var text = line[start ..< end].replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespaces)
        if startOffset > 0 {
            text = "…" + text
        }
        if end < line.endIndex {
            text += "…"
        }
        return text
    }
}
