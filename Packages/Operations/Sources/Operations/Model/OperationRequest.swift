import Core
import VFS

/// What the user asked for. The engine turns it into a plan and runs it (ADR 0005).
public enum OperationRequest: Sendable {
    /// Copy items into a folder, possibly on another provider.
    case copy(Transfer)
    /// Move items into a folder, possibly on another provider.
    case move(Transfer)
    /// Rename one item in place. `newName` is a single path component.
    case rename(Location, newName: String)
    /// Rename many items in place as one operation (swaps included). See ``BatchRename``.
    case batchRename(BatchRename)
    /// Create an empty folder at the location.
    case makeDirectory(Location)
    /// Create an empty file at the location.
    case makeFile(Location)
    /// Move items to the Trash. Needs ``ProviderCapabilities/trash``.
    case trash(any FileSystemProvider, [VFSPath])
    /// Delete items permanently. The UI must have confirmed this explicitly.
    case delete(any FileSystemProvider, [VFSPath])
    /// Pack items into a new archive file (zip, tar.gz). See ``ArchiveCreation``.
    case createArchive(ArchiveCreation)

    /// A short verb for logs and the operations list.
    public var kind: Kind {
        switch self {
        case .copy: .copy
        case .move: .move
        case .rename: .rename
        case .batchRename: .batchRename
        case .makeDirectory: .makeDirectory
        case .makeFile: .makeFile
        case .trash: .trash
        case .delete: .delete
        case .createArchive: .createArchive
        }
    }

    /// The case of an ``OperationRequest`` without its data.
    public enum Kind: String, Sendable, Hashable {
        case copy, move, rename, batchRename, makeDirectory, makeFile, trash, delete, createArchive
    }
}

/// A path together with the provider it belongs to.
public struct Location: Sendable {
    /// The file system.
    public var provider: any FileSystemProvider
    /// The path inside it.
    public var path: VFSPath

    /// Creates a location.
    public init(_ provider: any FileSystemProvider, _ path: VFSPath) {
        self.provider = provider
        self.path = path
    }
}

/// The input of a copy or move.
public struct Transfer: Sendable {
    /// Where the items come from.
    public var source: any FileSystemProvider
    /// The items to copy or move. They may sit in different folders.
    public var items: [VFSPath]
    /// Where they go.
    public var destination: any FileSystemProvider
    /// The folder that receives the items.
    public var folder: VFSPath
    /// A new name for the copy. Only allowed with a single item (the F5/F6 dialog lets the user edit it).
    public var targetName: String?

    /// Creates a transfer.
    public init(
        from source: any FileSystemProvider,
        items: [VFSPath],
        to destination: any FileSystemProvider,
        folder: VFSPath,
        targetName: String? = nil
    ) {
        self.source = source
        self.items = items
        self.destination = destination
        self.folder = folder
        self.targetName = targetName
    }

    /// `true` when source and destination are the same provider instance, so renames and native
    /// copies are possible.
    public var isSameProvider: Bool {
        source.id == destination.id
    }
}
