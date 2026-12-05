import Core

/// A provider with a Trash. Advertised with ``ProviderCapabilities/trash`` (see ADR 0006).
///
/// The operation engine uses it for the default "Delete" action. Without it, deleting is
/// permanent and the UI has to ask for explicit confirmation first.
public protocol TrashingProvider: FileSystemProvider {
    /// Moves a file or folder (with its contents) to the Trash.
    ///
    /// - Returns: Where the item ended up inside this provider, if known. Undo and "Put Back"
    ///   move it from there to its original path.
    /// - Throws: ``VFSError/notFound(_:)`` when nothing is at `path`.
    func trash(_ path: VFSPath) async throws -> VFSPath?
}
