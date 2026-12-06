import Core

/// One search result.
public struct SearchHit: Hashable, Sendable, Identifiable {
    /// The matching entry.
    public let item: FileItem
    /// Where the content matched, for content searches.
    public let content: ContentMatch?

    /// The item's path, unique within one search.
    public var id: VFSPath {
        item.path
    }

    /// Creates a hit.
    public init(item: FileItem, content: ContentMatch? = nil) {
        self.item = item
        self.content = content
    }
}

/// The first line of a file that matched a content search.
public struct ContentMatch: Hashable, Sendable {
    /// 1-based line number.
    public let lineNumber: Int
    /// The line, shortened around the match, for display. Never logged.
    public let preview: String

    /// Creates a match.
    public init(lineNumber: Int, preview: String) {
        self.lineNumber = lineNumber
        self.preview = preview
    }
}
