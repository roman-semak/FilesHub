import Core

/// One side of a compared folder pair.
public enum CompareSide: Sendable, Hashable {
    case left
    case right

    /// The opposite side.
    public var other: CompareSide {
        self == .left ? .right : .left
    }
}

/// The outcome of comparing one name on both sides.
public enum CompareStatus: Sendable, Hashable {
    /// Equal by the chosen ``CompareMode``. A folder is `same` when everything inside is.
    case same
    /// Only on the left.
    case leftOnly
    /// Only on the right.
    case rightOnly
    /// Both sides have it; the left one was modified later.
    case leftNewer
    /// Both sides have it; the right one was modified later.
    case rightNewer
    /// Both sides have it with the same date (or no dates) but different size or content.
    /// For a folder: something inside differs.
    case differs
    /// A file on one side and a folder on the other.
    case typeMismatch
    /// The entry could not be compared (a folder couldn't be listed, a file couldn't be read).
    case error(String)

    /// `true` for anything but ``same``.
    public var isDifference: Bool {
        self != .same
    }
}

/// A node of the compare result tree.
public struct CompareEntry: Sendable, Identifiable {
    /// The path from the compared roots.
    public let path: RelativePath
    /// The left entry, if there is one.
    public let left: FileItem?
    /// The right entry, if there is one.
    public let right: FileItem?
    /// How the two sides relate.
    public let status: CompareStatus
    /// Compared children of a folder present on both sides. One-sided folders are not walked:
    /// they are copied or deleted as a whole.
    public let children: [CompareEntry]

    /// Creates an entry.
    public init(
        path: RelativePath,
        left: FileItem?,
        right: FileItem?,
        status: CompareStatus,
        children: [CompareEntry] = []
    ) {
        self.path = path
        self.left = left
        self.right = right
        self.status = status
        self.children = children
    }

    /// The relative path, unique in one result.
    public var id: RelativePath {
        path
    }

    /// The name shown for the row.
    public var name: String {
        path.name
    }

    /// The entry on `side`.
    public func item(on side: CompareSide) -> FileItem? {
        side == .left ? left : right
    }

    /// `true` when either side is a folder.
    public var isDirectory: Bool {
        left?.kind == .directory || right?.kind == .directory
    }

    /// `true` when both sides are folders, so the entry has compared children.
    public var isSharedDirectory: Bool {
        left?.kind == .directory && right?.kind == .directory
    }
}
