import Core

/// One unit of work. The executor runs a ``Plan``'s steps in order.
enum Step: Sendable {
    /// Create a folder (a copied folder, or a new one). An existing folder is merged into.
    case makeDirectory(target: VFSPath, source: FileItem?)
    /// Copy a file or symlink. With `removeSource`, delete the source once the copy is committed
    /// (the copy + delete fallback of a move).
    case copyFile(source: FileItem, target: VFSPath, removeSource: Bool)
    /// Move with the provider's own `move` (same provider). Falls back to copy + delete on another volume.
    case moveItem(source: FileItem, target: VFSPath)
    /// Remove a source folder emptied by a move. Kept if something in it was skipped.
    case removeDirectory(VFSPath)
    /// Remove a moved file's source after its copy was committed. Added by the executor.
    case removeSourceFile(VFSPath)
    /// Rename in place. A taken name is an error, never a "replace".
    case rename(source: FileItem, target: VFSPath)
    /// Renames in place that form a cycle (`a → b`, `b → a`). Run in two phases through a temporary
    /// name and rolled back as a whole if one of them fails, so the cycle is all-or-nothing.
    /// Counts as one item in progress.
    case renameCycle([RenameMove])
    /// Create an empty file.
    case makeFile(VFSPath)
    /// Move to the Trash.
    case trash(FileItem)
    /// Delete permanently: files first, then their emptied folders.
    case delete(FileItem)
    /// Pack `members` into one new archive. One step, so a failure or cancel anywhere discards
    /// the whole archive (its writer is aborted) and nothing half-made is left.
    case createArchive(ArchiveCreation, members: [ArchiveMember])

    /// The item the step works on, for the "current item" display.
    var displayPath: VFSPath {
        switch self {
        case let .makeDirectory(target, source): source?.path ?? target
        case let .copyFile(source, _, _), let .moveItem(source, _), let .rename(source, _): source.path
        case let .renameCycle(moves): moves.first?.source.path ?? .root
        case let .removeDirectory(path), let .removeSourceFile(path), let .makeFile(path): path
        case let .trash(item), let .delete(item): item.path
        case let .createArchive(job, _): job.target
        }
    }

    /// Whether the step counts as one item in the totals.
    var countsAsItem: Bool {
        switch self {
        case .removeDirectory, .removeSourceFile: false
        default: true
        }
    }

    /// File data the step transfers.
    var byteCount: Int64 {
        switch self {
        case let .copyFile(source, _, _):
            source.size ?? 0
        case let .createArchive(_, members):
            members.reduce(0) { $0 + ($1.item.kind == .file ? $1.item.size ?? 0 : 0) }
        default:
            0
        }
    }
}

/// The steps of an operation and their totals.
struct Plan: Sendable {
    var steps: [Step] = []
    var totalItems = 0
    var totalBytes: Int64 = 0

    mutating func append(_ step: Step) {
        steps.append(step)
        totalItems += step.countsAsItem ? 1 : 0
        totalBytes += step.byteCount
    }

    mutating func append(contentsOf other: Plan) {
        steps.append(contentsOf: other.steps)
        totalItems += other.totalItems
        totalBytes += other.totalBytes
    }
}
