import Core

/// What an operation changed. Undo turns these entries into inverse operations.
public enum JournalEntry: Sendable, Equatable {
    /// The operation created this item (a copy, a new folder or file). Items inside a folder the
    /// operation created are not listed separately; items merged into an existing folder are.
    case created(VFSPath)
    /// An item now lives at `to` instead of `from` (rename or move).
    case moved(from: VFSPath, to: VFSPath)
    /// An item went to the Trash. `location` is where, if the provider said.
    case trashed(VFSPath, location: VFSPath?)
}

/// The end of an operation.
public struct OperationResult: Sendable {
    /// How it ended: ``OperationState/completed(skipped:)``, `.cancelled` or `.failed`.
    public var state: OperationState
    /// What it changed, in order.
    public var journal: [JournalEntry]
}
