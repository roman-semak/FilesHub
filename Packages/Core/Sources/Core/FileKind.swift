/// What kind of entry a ``FileItem`` is.
public enum FileKind: Hashable, Sendable, Codable {
    /// A regular file.
    case file
    /// A directory (or an S3 common prefix, a Drive folder, an archive folder…).
    case directory
    /// A symbolic link. Its target is in ``FileItem/symlinkTarget``.
    case symlink
    /// Sockets, devices, FIFOs and anything a provider cannot classify.
    case other
}
