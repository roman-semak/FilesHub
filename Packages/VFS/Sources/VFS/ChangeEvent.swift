import Core

/// A change reported by ``FileSystemProvider/watch(_:)``.
public enum ChangeEvent: Hashable, Sendable {
    /// A new entry appeared.
    case created(VFSPath)
    /// An entry's content or metadata changed.
    case modified(VFSPath)
    /// An entry was removed.
    case removed(VFSPath)
    /// Too many changes or the event history was lost: re-list the directory.
    case rescanNeeded(VFSPath)
}
