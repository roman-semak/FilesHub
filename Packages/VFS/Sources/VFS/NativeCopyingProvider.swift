import Core

/// A provider that copies a file inside itself without streaming it through the app: `clonefile` /
/// `copyfile` on a local disk, a server-side copy on S3. Advertised with
/// ``ProviderCapabilities/nativeCopy`` (see ADR 0006).
public protocol NativeCopyingProvider: FileSystemProvider {
    /// Copies one file from `from` to `to`, keeping its metadata where the provider can.
    ///
    /// It gives the same guarantees as ``FileSystemProvider/write(_:options:)``:
    /// - nothing appears at `to` until the copy is complete;
    /// - an existing file is replaced only when `options.overwrite` is `true`, otherwise it throws
    ///   ``VFSError/alreadyExists(_:)``.
    ///
    /// `progress` receives the total number of bytes copied so far. It is called at least once,
    /// with the full size, just before the copy is published. Cancellation is checked after every
    /// call and before publishing. A cancelled copy throws `CancellationError` and leaves nothing at `to`.
    ///
    /// Folders are not copied by this method. It throws ``VFSError/isADirectory(_:)``; the engine
    /// recreates folders itself.
    func copy(
        _ from: VFSPath,
        to: VFSPath,
        options: WriteOptions,
        progress: @Sendable (Int64) -> Void
    ) async throws
}
