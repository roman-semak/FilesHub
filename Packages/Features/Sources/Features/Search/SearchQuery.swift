import Core
import Foundation

/// What to look for and where: a name pattern, a content pattern and filters, all optional.
///
/// An empty query (no name, no content, default filters) finds every item below ``root``.
public struct SearchQuery: Hashable, Sendable {
    /// The folder to search in. Results are below it, never the folder itself.
    public var root: VFSPath
    /// Which names match; `nil` matches every name.
    public var name: NamePattern?
    /// Text the file must contain; `nil` skips content search. With content, only files match.
    public var content: ContentPattern?
    /// Kind, size, date, depth and exclusion filters.
    public var filters: SearchFilters
    /// Whether an index (Spotlight) may answer the query. `false` always searches folder by folder.
    public var allowsIndex: Bool

    /// Creates a query.
    public init(
        root: VFSPath,
        name: NamePattern? = nil,
        content: ContentPattern? = nil,
        filters: SearchFilters = SearchFilters(),
        allowsIndex: Bool = true
    ) {
        self.root = root
        self.name = name
        self.content = content
        self.filters = filters
        self.allowsIndex = allowsIndex
    }
}

/// A pattern for file names.
public struct NamePattern: Hashable, Sendable {
    /// How ``text`` is interpreted.
    public enum Mode: String, Hashable, Sendable, CaseIterable {
        /// The name contains the text.
        case substring
        /// Shell wildcards for the whole name: `*`, `?`, `[abc]`. Several patterns are separated by `;`,
        /// e.g. `*.swift;*.md` (Total Commander style).
        case glob
        /// A regular expression (ICU syntax) found anywhere in the name.
        case regex
    }

    /// The pattern as typed.
    public var text: String
    /// How the text is interpreted.
    public var mode: Mode
    /// `false` ignores letter case.
    public var isCaseSensitive: Bool

    /// Creates a name pattern.
    public init(_ text: String, mode: Mode = .substring, isCaseSensitive: Bool = false) {
        self.text = text
        self.mode = mode
        self.isCaseSensitive = isCaseSensitive
    }
}

/// Text to find inside files. Matching works line by line (like `grep`): a match never spans lines.
public struct ContentPattern: Hashable, Sendable {
    /// The text or regular expression.
    public var text: String
    /// `true` treats ``text`` as a regular expression (ICU syntax).
    public var isRegex: Bool
    /// `false` ignores letter case.
    public var isCaseSensitive: Bool

    /// Creates a content pattern.
    public init(_ text: String, isRegex: Bool = false, isCaseSensitive: Bool = false) {
        self.text = text
        self.isRegex = isRegex
        self.isCaseSensitive = isCaseSensitive
    }
}
