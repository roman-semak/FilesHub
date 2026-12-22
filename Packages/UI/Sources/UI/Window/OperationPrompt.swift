import Core
import Foundation
import Operations
import VFS

/// A dialog a file command needs before it can run. The window shows at most one.
public enum OperationPrompt: Identifiable {
    /// F5 / F6: confirm or edit the destination.
    case transfer(TransferDraft)
    /// New folder, new file, rename: ask for a name.
    case name(NameDraft)
    /// Permanent delete: always confirmed.
    case deletion(DeletionDraft)
    /// A pasted or dropped move that is a copy and a delete (S3): confirmed once before it starts.
    case moveWarning(MoveWarningDraft)
    /// Create Archive: name, format and where it goes.
    case archive(ArchiveDraft)

    /// The draft's id, so a corrected draft keeps the same dialog.
    public var id: UUID {
        switch self {
        case let .transfer(draft): draft.id
        case let .name(draft): draft.id
        case let .deletion(draft): draft.id
        case let .moveWarning(draft): draft.id
        case let .archive(draft): draft.id
        }
    }
}

/// A copy or move waiting for its destination.
public struct TransferDraft {
    /// Identifies the dialog.
    public let id = UUID()
    /// Move instead of copy.
    public let isMove: Bool
    /// Where the items are.
    public let source: any FileSystemProvider
    /// The items.
    public let items: [FileItem]
    /// Where they go.
    public let destination: any FileSystemProvider
    /// The destination as the user can edit it: a folder, or for one item a new full path.
    public var destinationPath: String
    /// Why the last confirmation was refused, if it was.
    public var error: String?

    /// A move that copies and then deletes instead of renaming; the dialog says so.
    public var isCopyThenDelete: Bool {
        isMove && MoveSafety.isCopyThenDelete(from: source, to: destination)
    }
}

/// A name the user is asked for.
public struct NameDraft {
    /// What the name is for.
    public enum Purpose {
        /// Create a folder.
        case newFolder
        /// Create an empty file.
        case newFile
        /// Rename this item.
        case rename(FileItem)
    }

    /// Identifies the dialog.
    public let id = UUID()
    /// What the name is for.
    public let purpose: Purpose
    /// The pane's file system.
    public let provider: any FileSystemProvider
    /// The folder the item is (or will be) in.
    public let folder: VFSPath
    /// The suggested name.
    public var name: String

    /// Whether the name is for a new folder or file (not a rename).
    var createsItem: Bool {
        if case .rename = purpose {
            false
        } else {
            true
        }
    }

    /// Why the last confirmation was refused, if it was.
    public var error: String?

    /// A rename on a file system without real renames (S3): the dialog says it copies and deletes.
    public var isCopyThenDelete: Bool {
        guard case .rename = purpose else { return false }
        return provider.capabilities.contains(.moveIsCopy)
    }
}

/// Items about to be deleted permanently.
public struct DeletionDraft {
    /// Identifies the dialog.
    public let id = UUID()
    /// The items' file system.
    public let provider: any FileSystemProvider
    /// What will be deleted.
    public let items: [FileItem]
    /// `true` when the user asked for the Trash but this location has none.
    public let trashUnavailable: Bool
}

/// A move started by paste or drop that copies and then deletes (see ``ProviderCapabilities/moveIsCopy``).
public struct MoveWarningDraft {
    /// Identifies the dialog.
    public let id = UUID()
    /// The move to run once confirmed.
    public let transfer: Transfer
}
