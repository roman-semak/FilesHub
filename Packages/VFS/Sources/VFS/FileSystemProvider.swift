import Core
import Foundation

/// The single abstraction over every file system: local disk, SFTP, S3, archives…
///
/// Conformers must pass the shared contract suite (`VFSContract`). Methods that a provider does
/// not support throw ``VFSError/unsupported(_:)`` and the matching ``capabilities`` flag is off.
public protocol FileSystemProvider: Sendable {
    /// Identifier of this provider instance.
    var id: ProviderID { get }

    /// What this provider can do. The UI and the operation engine check this before calling a method.
    var capabilities: ProviderCapabilities { get }

    /// Lists the direct children of a directory in batches, so the UI can show the first rows early.
    /// The stream finishes after the last batch. It throws ``VFSError/notFound(_:)`` or
    /// ``VFSError/notADirectory(_:)``. The order of items is unspecified.
    func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error>

    /// Metadata of a single entry. Throws ``VFSError/notFound(_:)``.
    func stat(_ path: VFSPath) async throws -> FileItem

    /// Streams the file content in chunks, optionally limited to a byte range
    /// (requires ``ProviderCapabilities/randomAccess``).
    func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error>

    /// Opens a writer for `path`. Nothing appears at `path` until ``FileWriter/commit()`` succeeds.
    /// Throws ``VFSError/alreadyExists(_:)`` if the file exists and `options.overwrite` is `false`.
    func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter

    /// Moves or renames an entry. Throws ``VFSError/alreadyExists(_:)`` if `to` exists.
    func move(_ from: VFSPath, to: VFSPath) async throws

    /// Permanently deletes an entry. A non-empty directory requires `recursive: true`,
    /// otherwise it throws ``VFSError/directoryNotEmpty(_:)``. Moving to the Trash is a separate,
    /// optional ability: see ``TrashingProvider``.
    func delete(_ path: VFSPath, recursive: Bool) async throws

    /// Creates one directory. The parent must exist. Throws ``VFSError/alreadyExists(_:)``.
    func makeDirectory(_ path: VFSPath) async throws

    /// Change notifications for a directory, or `nil` if the provider cannot watch
    /// (``ProviderCapabilities/watch`` is off).
    func watch(_ path: VFSPath) -> AsyncStream<ChangeEvent>?
}
