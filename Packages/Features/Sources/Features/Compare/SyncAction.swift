import Core

/// How to synchronize a compared folder pair.
public enum SyncMode: String, CaseIterable, Sendable, Hashable {
    /// Copy what is new or newer on the source side. Nothing on the destination is deleted, and a
    /// newer destination file is left alone.
    case update
    /// Make the destination an exact copy of the source: copy new and changed files (even over newer
    /// ones) and delete what exists only on the destination (Trash where the provider has one).
    case mirror
    /// Copy what is new or newer to the other side, both ways. It never deletes: without a stored
    /// snapshot, "deleted on one side" can't be told from "new on the other" (see the M5 plan, Risks).
    case twoWay
}

/// The source side of a one-way sync.
public enum SyncDirection: String, CaseIterable, Sendable, Hashable {
    /// Left is the source, right the destination.
    case leftToRight
    /// Right is the source, left the destination.
    case rightToLeft

    /// The side files are copied from.
    public var source: CompareSide {
        self == .leftToRight ? .left : .right
    }
}

/// One step of a sync plan: copy one entry to the other side, or delete it.
public struct SyncAction: Sendable, Identifiable, Hashable {
    /// What the step does.
    public enum Kind: Sendable, Hashable {
        /// Copy an entry (a file, or a whole folder) that the other side lacks.
        case copy
        /// Copy a file over the other side's version. `destinationIsNewer` warns that newer data
        /// is replaced (mirror mode).
        case replace(destinationIsNewer: Bool)
        /// Move an entry the other side lacks to the Trash (mirror mode).
        case trash
        /// Delete an entry permanently: its provider has no Trash. The UI must confirm it explicitly.
        case deletePermanently
    }

    /// What the step does.
    public let kind: Kind
    /// For copies: the side copied from. For deletions: the side deleted on.
    public let side: CompareSide
    /// The entry's path from the compared roots; unique in a plan.
    public let path: RelativePath
    /// The entry copied or deleted, on ``side``.
    public let item: FileItem
    /// For copies: the folder on the other side that receives the entry. It exists already.
    public let destinationFolder: VFSPath?
    /// `false` when the user unchecked the step in the preview.
    public var isIncluded = true

    /// Creates an action.
    public init(kind: Kind, side: CompareSide, path: RelativePath, item: FileItem, destinationFolder: VFSPath?) {
        self.kind = kind
        self.side = side
        self.path = path
        self.item = item
        self.destinationFolder = destinationFolder
    }

    /// The relative path.
    public var id: RelativePath {
        path
    }

    /// `true` for ``Kind/trash`` and ``Kind/deletePermanently``.
    public var isDeletion: Bool {
        kind == .trash || kind == .deletePermanently
    }
}

/// An entry the sync leaves alone and shows to the user instead.
public struct SyncConflict: Sendable, Identifiable, Hashable {
    /// Why the entry isn't synchronized.
    public enum Reason: Sendable, Hashable {
        /// Both sides changed (different content, same or unknown date): which one wins is the
        /// user's call.
        case bothChanged
        /// A file on one side and a folder on the other.
        case typeMismatch
        /// It couldn't be compared.
        case error(String)
    }

    /// The entry's path from the compared roots.
    public let path: RelativePath
    /// Why it's listed.
    public let reason: Reason

    /// Creates a conflict.
    public init(path: RelativePath, reason: Reason) {
        self.path = path
        self.reason = reason
    }

    /// The relative path.
    public var id: RelativePath {
        path
    }
}
