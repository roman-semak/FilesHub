import Core
import Operations
import VFS

/// One row of the preview: an item, its new name and what is wrong with it.
public struct RenameRow: Sendable, Identifiable, Equatable {
    /// The item as it is now.
    public let item: FileItem
    /// The name it would get.
    public let newName: String
    /// Problems and notes, most important first. Empty when all is well.
    public let issues: [RenameIssue]

    /// Creates a row.
    public init(item: FileItem, newName: String, issues: [RenameIssue]) {
        self.item = item
        self.newName = newName
        self.issues = issues
    }

    /// The item's path.
    public var id: VFSPath {
        item.path
    }

    /// `true` if any issue keeps Rename disabled.
    public var isBlocked: Bool {
        issues.contains(where: \.isBlocking)
    }

    /// `true` if the name changes.
    public var isChanged: Bool {
        newName != item.name
    }
}

/// The result of ``RenamePlanner/preview(of:siblings:)``: what Rename would do, and whether it may.
public struct RenamePreview: Sendable, Equatable {
    /// One row per item, in the order given.
    public let rows: [RenameRow]
    /// A problem with the rules themselves (bad pattern or regex). Rows then keep their old names.
    public let error: BatchRenameError?

    /// Creates a preview.
    public init(rows: [RenameRow], error: BatchRenameError?) {
        self.rows = rows
        self.error = error
    }

    /// Rows that keep Rename disabled.
    public var blockedCount: Int {
        rows.count { $0.isBlocked }
    }

    /// Rows whose name changes.
    public var changedCount: Int {
        rows.count(where: \.isChanged)
    }

    /// Rename is possible: the rules are valid, no row is blocked and at least one name changes.
    public var canRename: Bool {
        error == nil && blockedCount == 0 && changedCount > 0
    }

    /// The renames to run, unchanged rows left out.
    public var entries: [BatchRename.Entry] {
        rows.filter(\.isChanged).map { BatchRename.Entry(path: $0.item.path, newName: $0.newName) }
    }

    /// The operation that applies this preview, or `nil` when ``canRename`` is `false`.
    public func request(on provider: any FileSystemProvider) -> OperationRequest? {
        guard canRename else { return nil }
        return .batchRename(BatchRename(provider: provider, entries: entries))
    }
}
