import Foundation

/// What a coloured piece of source is. The UI maps each kind to a colour.
public enum SyntaxTokenKind: String, CaseIterable, Sendable, Hashable {
    /// Language keywords, attributes, Markdown headings.
    case keyword
    /// String and character literals, code spans.
    case string
    /// Comments.
    case comment
    /// Numbers, booleans in data formats, CSS colours.
    case number
    /// HTML/XML tag names.
    case tag
    /// Attribute names, object keys, shell variables, links.
    case attribute
}

/// A coloured range of the text. Ranges are `NSRange`s (UTF-16), as `NSTextView` uses.
public struct SyntaxToken: Hashable, Sendable {
    /// What it is.
    public let kind: SyntaxTokenKind
    /// Where it is, in UTF-16 units.
    public let range: NSRange

    /// Creates a token.
    public init(_ kind: SyntaxTokenKind, _ range: NSRange) {
        self.kind = kind
        self.range = range
    }
}
