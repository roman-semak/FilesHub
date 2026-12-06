import Foundation

/// A small regex-based highlighter: keywords, strings, comments, numbers (and tags/attributes for
/// markup). It isn't a parser: it trades exactness for being tiny, dependency-free and fast enough
/// to re-run on every keystroke over the edited lines (see ``HighlightPlanner``).
public struct SyntaxHighlighter: Sendable {
    /// The language this highlighter colours.
    public let language: SyntaxLanguage
    private let expression: NSRegularExpression?
    private let kinds: [SyntaxTokenKind]

    /// Builds the highlighter for `language`.
    public init(language: SyntaxLanguage) {
        self.language = language
        let rules = SyntaxRules.rules(for: language)
        kinds = rules.map(\.kind)
        // One alternation scanned left to right: each rule is one capturing group.
        let pattern = rules.map { "(\($0.pattern))" }.joined(separator: "|")
        expression = try? NSRegularExpression(pattern: pattern)
    }

    /// The tokens in `range` of `text`. Look-behinds and `^` see the text outside the range, so a
    /// line is coloured the same whether it's highlighted alone or with the whole file.
    public func tokens(in text: NSString, range: NSRange) -> [SyntaxToken] {
        guard let expression else { return [] }
        var tokens: [SyntaxToken] = []
        // Transparent, non-anchoring bounds: the range is a window onto the full text, not a new string.
        let options: NSRegularExpression.MatchingOptions = [.withTransparentBounds, .withoutAnchoringBounds]
        expression.enumerateMatches(in: text as String, options: options, range: range) { match, _, _ in
            guard let match, match.range.length > 0 else { return }
            for (index, kind) in kinds.enumerated() where match.range(at: index + 1).location != NSNotFound {
                tokens.append(SyntaxToken(kind, match.range))
                return
            }
        }
        return tokens
    }

    /// The tokens of the whole `text`.
    public func tokens(in text: String) -> [SyntaxToken] {
        let string = text as NSString
        return tokens(in: string, range: NSRange(location: 0, length: string.length))
    }
}
