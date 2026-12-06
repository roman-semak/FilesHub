import Core
import Foundation

/// What a file looked like when it was loaded: enough to tell whether it changed since.
public struct FileStamp: Hashable, Sendable {
    /// Size in bytes, if known.
    public let size: Int64?
    /// Modification date, if known.
    public let modified: Date?

    /// The stamp of `item`.
    public init(_ item: FileItem) {
        size = item.size
        modified = item.modified
    }

    /// Creates a stamp from its parts.
    public init(size: Int64?, modified: Date?) {
        self.size = size
        self.modified = modified
    }
}
